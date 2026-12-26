import Foundation

public enum ImageKind: Equatable, Sendable {
    case windows
    case raw

    public static func detect(_ image: URL) throws -> ImageKind {
        let file = try FileHandle(forReadingFrom: image)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        let head = [UInt8](try file.read(upToCount: 1024) ?? Data())
        guard head.count == 1024 else { throw StickError("This file is too small to be a bootable image.") }

        let compressed: [[UInt8]] = [
            [0xFD, 0x37, 0x7A, 0x58, 0x5A], [0x1F, 0x8B], [0x28, 0xB5, 0x2F, 0xFD], [0x42, 0x5A, 0x68], [0x50, 0x4B, 3, 4],
            [0x37, 0x7A, 0xBC, 0xAF],
        ]
        if compressed.contains(where: { head.starts(with: $0) }) {
            throw StickError("This file is compressed. Unpack it first, then choose the image inside.")
        }

        // An ISO records its own length, which exposes an unfinished download.
        try file.seek(toOffset: 32768)
        let volume = [UInt8](try file.read(upToCount: 84) ?? Data())
        if volume.count == 84, volume[1...5].elementsEqual("CD001".utf8) {
            let blocks = (0..<4).reduce(UInt64(0)) { $0 | UInt64(volume[80 + $1]) << (8 * UInt64($1)) }
            if blocks * 2048 > size { throw StickError("This ISO is incomplete. Download it again.") }
        }

        if hasPartitionTable(head) { return .raw }
        return try withMounted(image) { root in
            _ = try WindowsWriter.files(in: root)
            return .windows
        }
    }

    static func hasPartitionTable(_ head: [UInt8]) -> Bool {
        if head[512..<520].elementsEqual("EFI PART".utf8) { return true }
        guard head[510] == 0x55, head[511] == 0xAA else { return false }
        let entries = (0..<4).map { head[(446 + $0 * 16)..<(462 + $0 * 16)] }
        return entries.allSatisfy { $0.first == 0 || $0.first == 0x80 }
            && entries.contains { $0[$0.startIndex + 4] != 0 && $0.suffix(4).contains { $0 != 0 } }
    }

    static func withMounted<T>(_ image: URL, _ body: (URL) throws -> T) throws -> T {
        let mount = FileManager.default.temporaryDirectory.appending(path: "StickMaker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }
        let path = mount.path(percentEncoded: false)
        do {
            try Shell.diskutil("image", "attach", "--readOnly", "--nobrowse", "--mountPoint", path, image.path(percentEncoded: false))
        } catch {
            throw StickError("This isn't a Windows ISO or an image that can be written to a stick.")
        }
        // Must run before the folder is removed: a mounted, read-only image can't be deleted from.
        defer { _ = Disk.eject(path) }
        return try body(mount)
    }
}
