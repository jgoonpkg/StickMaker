import CryptoKit
import Foundation

/// Small FAT32 partition that starts the PC, plus an exFAT one with everything,
/// because install.wim is over FAT32's 4 GB file limit.
enum WindowsWriter {
    struct File: Equatable {
        let path: String
        let size: Int64
        var isBoot: Bool { WindowsWriter.isBoot(path) }
    }

    static let bootPartition: Int64 = 2_000_000_000

    /// Nothing else may go on BOOT: Setup picks the wrong partition if it finds SetupHost.exe there.
    static func isBoot(_ path: String) -> Bool {
        let path = path.lowercased()
        return path.hasPrefix("boot/") || path.hasPrefix("efi/") || ["bootmgr", "bootmgr.efi", "sources/boot.wim"].contains(path)
    }

    /// Every file in a Windows installer, or an error if this isn't one.
    static func files(in root: URL) throws -> [File] {
        let files = try regularFiles(in: root)
        let names = Set(files.map { $0.path.lowercased() })
        guard names.contains("sources/boot.wim"),
            names.contains("sources/install.wim") || names.contains("sources/install.esd"),
            names.contains("efi/boot/bootx64.efi") || names.contains("efi/boot/bootaa64.efi")
        else { throw StickError("This isn't a Windows installer, and it can't be written to a stick as it is.") }
        return files
    }

    static func regularFiles(in root: URL) throws -> [File] {
        let base = root.path(percentEncoded: false)
        var failure: Error?
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(atPath: base) else { throw StickError("Could not read \(base)") }
        var files: [File] = []
        for case let path as String in walker {
            do {
                let values = try root.appending(path: path).resourceValues(forKeys: Set(keys))
                if values.isRegularFile == true { files.append(File(path: path, size: Int64(values.fileSize ?? 0))) }
            } catch { failure = error }
        }
        if let failure { throw failure }
        return files
    }

    static func checkFits(_ files: [File], diskSize: Int64) throws {
        let boot = files.filter(\.isBoot).reduce(0) { $0 + $1.size }
        let all = files.reduce(0) { $0 + $1.size }
        guard boot < bootPartition * 9 / 10 else {
            throw StickError("This Windows version's startup files are too big for the 2 GB boot partition.")
        }
        let needed = bootPartition + all + all / 20
        guard needed <= diskSize else {
            throw StickError("This stick is too small. It needs at least \(needed.formatted(.byteCount(style: .file))).")
        }
    }

    static func write(from root: URL, to disk: String, recheck: () throws -> Void, progress: ProgressHandler) throws {
        let files = try files(in: root)
        try recheck()
        try Disk.unmount(disk, forceIfBusy: true)
        try recheck()
        progress(StickProgress(step: "Erasing", fraction: 0))
        try Shell.diskutil("partitionDisk", disk, "MBR", "FAT32", "BOOT", "2g", "ExFAT", "WININSTALL", "R")

        var (boot, install) = try mountPoints(disk)
        for volume in [boot, install] {  // asks Spotlight to leave the stick alone
            try Data().write(to: volume.appending(path: ".metadata_never_index"))
        }
        let digests = try copy(files, from: root, boot: boot, install: install, progress: progress)
        for volume in [boot, install] { try removeMacFiles(in: volume, keeping: files) }

        // Remounting makes the check read the stick and not the Mac's memory.
        try Disk.unmount(disk, forceIfBusy: false)
        try Shell.diskutil("mountDisk", disk)
        (boot, install) = try mountPoints(disk)
        try verify(files, digests: digests, boot: boot, install: install, progress: progress)
    }

    static func mountPoints(_ disk: String) throws -> (boot: URL, install: URL) {
        func mountPoint(_ partition: String) throws -> URL {
            for _ in 0..<20 {
                if let path = try Shell.diskutilPlist("info", "-plist", partition)["MountPoint"] as? String, !path.isEmpty {
                    return URL(filePath: path)
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            throw StickError("macOS did not mount the stick's new partitions.")
        }
        return (try mountPoint(disk + "s1"), try mountPoint(disk + "s2"))
    }

    static func copy(_ files: [File], from root: URL, boot: URL, install: URL, progress: ProgressHandler) throws -> [String: SHA256.Digest]
    {
        let total = Double(max(1, files.reduce(0) { $0 + $1.size }))
        let block = Block()
        var digests: [String: SHA256.Digest] = [:]
        var done = 0
        for file in files {
            let source = try openFile(root.appending(path: file.path), O_RDONLY)
            defer { close(source) }
            var targets: [Int32] = []
            defer { targets.forEach { close($0) } }
            for volume in file.isBoot ? [boot, install] : [install] {
                let target = volume.appending(path: file.path)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                targets.append(try openFile(target, O_WRONLY | O_CREAT | O_EXCL))
            }
            var hash = SHA256()
            while true {
                try Task.checkCancellation()
                let count = try block.fill(from: source)
                if count == 0 { break }
                hash.update(bufferPointer: block.prefix(count))
                for target in targets { try block.write(count, to: target) }
                done += count
                progress(StickProgress(step: "Copying", fraction: Double(done) / total))
            }
            digests[file.path] = hash.finalize()
        }
        return digests
    }

    /// macOS can store its own tags on the stick as hidden "._" files.
    static func removeMacFiles(in volume: URL, keeping files: [File]) throws {
        let known = Set(files.map(\.path))
        for file in try regularFiles(in: volume) where !known.contains(file.path) {
            let url = volume.appending(path: file.path)
            if url.lastPathComponent.hasPrefix("._") { try FileManager.default.removeItem(at: url) }
        }
    }

    static func verify(_ files: [File], digests: [String: SHA256.Digest], boot: URL, install: URL, progress: ProgressHandler) throws {
        // Hidden top-level folders such as .Spotlight-V100 are macOS's own and Setup ignores them.
        let onBoot = Set(try regularFiles(in: boot).map { $0.path.lowercased() }.filter { !$0.hasPrefix(".") })
        guard onBoot == Set(files.filter(\.isBoot).map { $0.path.lowercased() }) else {
            throw StickError("The boot partition doesn't hold exactly the files it should.")
        }
        let checks = files.map { (install, $0) } + files.filter(\.isBoot).map { (boot, $0) }
        let total = Double(max(1, checks.reduce(0) { $0 + $1.1.size }))
        var done = 0
        for (volume, file) in checks {
            let digest = try sha256(of: volume.appending(path: file.path)) {
                done += $0
                progress(StickProgress(step: "Checking", fraction: Double(done) / total))
            }
            guard digest == digests[file.path] else {
                throw StickError("\(file.path) doesn't match the ISO. The stick may be faulty: try another one.")
            }
        }
    }
}
