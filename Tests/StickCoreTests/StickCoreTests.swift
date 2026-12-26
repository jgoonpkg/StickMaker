import CryptoKit
import Foundation
import Testing

@testable import StickCore

// Never touches a real drive: the writers run against temporary disk images.
@Suite(.serialized) final class StickCoreTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "StickMakerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: Drives

    let stick: [String: Any] = [
        "DeviceIdentifier": "disk7", "WholeDisk": true, "Internal": false, "WritableMedia": true,
        "BusProtocol": "USB", "VirtualOrPhysical": "Physical", "TotalSize": Int64(31_042_043_904),
        "DeviceBlockSize": 512, "MediaName": "USB DISK 3.0",
    ]
    let list: [String: Any] = [
        "AllDisksAndPartitions": [
            ["DeviceIdentifier": "disk7", "Partitions": [["DeviceIdentifier": "disk7s1", "VolumeName": "BOOT"]]],
            [
                "DeviceIdentifier": "disk9", "APFSPhysicalStores": [["DeviceIdentifier": "disk7s2"]],
                "APFSVolumes": [["DeviceIdentifier": "disk9s1", "VolumeName": "Backup"]],
            ],
            ["DeviceIdentifier": "disk70", "VolumeName": "Other"],
        ]
    ]

    func disk(_ changes: [String: Any] = [:], startup: [String] = ["disk0s2"], registry: UInt64? = 1) -> Disk? {
        Disk(info: stick.merging(changes) { $1 }, list: list, startupStores: startup, registryID: registry)
    }

    @Test func listsOnlySafeDrives() {
        #expect(disk()?.volumes == ["BOOT", "Backup"])
        #expect(disk(["Internal": true]) == nil)
        #expect(disk(["WholeDisk": false]) == nil)
        #expect(disk(["WritableMedia": false]) == nil)
        #expect(disk(["BusProtocol": "Disk Image"]) == nil)
        #expect(disk(["VirtualOrPhysical": "Virtual"]) == nil)
        #expect(disk(startup: ["disk7s2"]) == nil)
        #expect(disk(startup: ["disk70s2"]) != nil)
        #expect(disk(registry: nil) == nil)
    }

    @Test func recheckStopsOnAnyChange() throws {
        let chosen = try #require(disk())
        try chosen.recheck(in: [chosen])
        let changed = [
            disk(["TotalSize": Int64(16_000_000_000)]), disk(["MediaName": "Other"]),
            disk(["DeviceIdentifier": "disk8"]), disk(registry: 2),
        ]
        for other in changed {
            let other = try #require(other)
            #expect(throws: StickError.self) { try chosen.recheck(in: [other]) }
        }
        #expect(throws: StickError.self) { try chosen.recheck(in: []) }
    }

    @Test func realListNeverHasTheStartupDrive() throws {
        let startup = try Shell.diskutilPlist("info", "-plist", "/")["APFSPhysicalStores"] as? [[String: Any]] ?? []
        let store = try #require(startup.first?["APFSPhysicalStore"] as? String)
        #expect(try !Disk.external().contains { Disk.belongs(store, to: $0.id) })
    }

    // MARK: Images

    func image(_ name: String, _ bytes: Data) throws -> URL {
        let url = folder.appending(path: name)
        try bytes.write(to: url)
        return url
    }

    /// Looks like a Linux ISO: a partition table, then data that isn't a whole number of blocks.
    func linuxImage() throws -> URL {
        var bytes = Data((0..<(5 << 20) + 700).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
        bytes.replaceSubrange(446..<510, with: [0x80, 0, 0, 0, 0x17, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0, 0] + [UInt8](repeating: 0, count: 48))
        bytes.replaceSubrange(510..<512, with: [0x55, 0xAA])
        return try image("linux.iso", bytes)
    }

    func windowsFolder(_ files: [String]) throws -> URL {
        let root = folder.appending(path: "windows")
        for path in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("contents of \(path)".utf8).write(to: url)
        }
        return root
    }

    let windowsFiles = [
        "setup.exe", "bootmgr", "bootmgr.efi", "boot/bcd", "efi/boot/bootx64.efi",
        "sources/boot.wim", "sources/install.wim", "sources/setuphost.exe",
    ]

    @Test func detectsImages() throws {
        #expect(try ImageKind.detect(linuxImage()) == .raw)
        #expect(throws: StickError.self) { try ImageKind.detect(image("small.iso", Data(count: 10))) }
        #expect(throws: StickError.self) { try ImageKind.detect(image("zeros.iso", Data(count: 1 << 20))) }
        #expect(throws: StickError.self) {
            try ImageKind.detect(image("a.img.xz", Data([0xFD, 0x37, 0x7A, 0x58, 0x5A]) + Data(count: 2000)))
        }

        let windows = folder.appending(path: "win.iso")
        try Shell.run(
            "/usr/bin/hdiutil", ["makehybrid", "-iso", "-joliet", "-quiet", "-o", windows.path(), windowsFolder(windowsFiles).path()])
        #expect(try ImageKind.detect(windows) == .windows)
        // Declares more data than the file has, as an unfinished download does.
        var cut = try Data(contentsOf: windows)
        cut.replaceSubrange(32848..<32852, with: withUnsafeBytes(of: UInt32(cut.count / 2048 + 1).littleEndian) { Data($0) })
        #expect(throws: StickError("This ISO is incomplete. Download it again.")) {
            try ImageKind.detect(image("cut.iso", cut))
        }
    }

    @Test func bootPartitionTakesOnlyStartupFiles() {
        #expect(WindowsWriter.isBoot("EFI/Boot/bootx64.efi"))
        #expect(WindowsWriter.isBoot("sources/BOOT.WIM"))
        #expect(!WindowsWriter.isBoot("sources/SetupHost.exe"))
        #expect(!WindowsWriter.isBoot("sources/install.wim"))
        #expect(throws: StickError.self) {
            try WindowsWriter.checkFits([.init(path: "sources/install.wim", size: 8 << 30)], diskSize: 8_000_000_000)
        }
    }

    // MARK: Writing

    func withFakeStick(_ size: String, _ body: (String) throws -> Void) throws {
        let file = folder.appending(path: "stick.dmg")
        try Shell.diskutil("image", "create", "blank", "--fs", "None", "--format", "RAW", "--size", size, file.path())
        let output = String(decoding: try Shell.diskutil("image", "attach", "--noMount", file.path()), as: UTF8.self)
        let id = try #require(output.firstMatch(of: /\/dev\/(disk\d+)/)).1
        let info = try Shell.diskutilPlist("info", "-plist", String(id))
        try #require(info["BusProtocol"] as? String == "Disk Image")
        defer { _ = Disk.eject(String(id)) }
        try body(String(id))
    }

    @Test func writesAndChecksRawImage() throws {
        let image = try linuxImage()
        try withFakeStick("16m") { disk in
            #expect(throws: StickError("swapped")) {
                try RawWriter.write(image, to: disk, blockSize: 512, recheck: { throw StickError("swapped") }, progress: { _ in })
            }
            let device = try Shell.openDevice("/dev/r\(disk)")
            defer { close(device) }
            let block = Block()
            _ = try block.fill(from: device)
            #expect(block.prefix(Block.size).allSatisfy { $0 == 0 })  // the failed recheck wrote nothing

            try RawWriter.write(image, to: disk, blockSize: 512, recheck: {}, progress: { _ in })
            var padded = try Data(contentsOf: image)
            padded.append(Data(count: 512 - padded.count % 512))
            let digest = SHA256.hash(data: padded)
            try RawWriter.verify(device, length: padded.count, expected: digest, progress: { _ in })

            lseek(device, 1 << 20, SEEK_SET)
            _ = try block.fill(from: device, limit: 512)
            block.bytes[3] ^= 1
            lseek(device, 1 << 20, SEEK_SET)
            try block.write(512, to: device)
            #expect(throws: StickError.self) { try RawWriter.verify(device, length: padded.count, expected: digest, progress: { _ in }) }
        }
    }

    @Test func writesAndChecksWindowsStick() throws {
        let root = try windowsFolder(windowsFiles)
        try withFakeStick("4g") { disk in
            try WindowsWriter.write(from: root, to: disk, recheck: {}, progress: { _ in })

            let (boot, install) = try WindowsWriter.mountPoints(disk)
            let onStick = try (WindowsWriter.regularFiles(in: boot) + WindowsWriter.regularFiles(in: install)).map(\.path)
            #expect(!onStick.contains { $0.contains("._") })
            #expect(Set(onStick.filter { !$0.hasPrefix(".") }) == Set(windowsFiles))

            let files = try WindowsWriter.files(in: root)
            let digests = try Dictionary(uniqueKeysWithValues: files.map { ($0.path, try sha256(of: root.appending(path: $0.path))) })
            let target = install.appending(path: "sources/install.wim")
            var bytes = try Data(contentsOf: target)
            bytes[0] ^= 1
            try bytes.write(to: target)
            #expect(throws: StickError.self) {
                try WindowsWriter.verify(files, digests: digests, boot: boot, install: install, progress: { _ in })
            }
            // Something holding a file open, as Spotlight does, must not stop a new stick.
            let busy = try openFile(target, O_RDONLY)
            defer { close(busy) }
            try WindowsWriter.write(from: root, to: disk, recheck: {}, progress: { _ in })
            try bytes.write(to: boot.appending(path: "sources/SetupHost.exe"))
            #expect(throws: StickError("The boot partition doesn't hold exactly the files it should.")) {
                try WindowsWriter.verify(files, digests: digests, boot: boot, install: install, progress: { _ in })
            }
        }
    }

    /// Sends an open file the way authopen does. The password prompt itself needs a person.
    @Test func receivesAnOpenFile() throws {
        let file = try openFile(image("plain.txt", Data("hello".utf8)), O_RDONLY)
        defer { close(file) }
        var sockets: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        defer { close(sockets[0]) }
        var control: [Int32] = [16, SOL_SOCKET, SCM_RIGHTS, file]
        var byte: UInt8 = 0
        let sent = withUnsafeMutablePointer(to: &byte) { bytePointer in
            control.withUnsafeMutableBytes { controlBytes in
                var vector = iovec(iov_base: bytePointer, iov_len: 1)
                return withUnsafeMutablePointer(to: &vector) {
                    var message = msghdr()
                    message.msg_iov = $0
                    message.msg_iovlen = 1
                    message.msg_control = controlBytes.baseAddress
                    message.msg_controllen = 16
                    return sendmsg(sockets[1], &message, 0)
                }
            }
        }
        close(sockets[1])
        #expect(sent == 1)
        let received = try #require(Shell.receiveDescriptor(from: sockets[0]))
        defer { close(received) }
        #expect(received != file)
        #expect(try Block().fill(from: received) == 5)
        #expect(Shell.receiveDescriptor(from: sockets[0]) == nil)  // closed without a file, as when access is refused
    }
}
