import CryptoKit
import Foundation

enum RawWriter {
    /// `recheck` runs after the device is open and before the first write.
    static func write(_ image: URL, to disk: String, blockSize: Int, recheck: () throws -> Void, progress: ProgressHandler) throws {
        let source = try openFile(image, O_RDONLY)
        defer { close(source) }
        let total = Double(max(1, lseek(source, 0, SEEK_END)))
        lseek(source, 0, SEEK_SET)

        try recheck()
        try Disk.unmount(disk, forceIfBusy: true)
        // Kept open until the check is done, so macOS can't mount the new contents and change them.
        let device = try Shell.openDevice("/dev/r\(disk)")
        defer { close(device) }
        try recheck()

        let block = Block()
        var written = 0
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            let count = try block.fill(from: source)
            if count == 0 { break }
            // Devices only accept whole blocks, so the end is padded with zeros.
            let padded = (count + blockSize - 1) / blockSize * blockSize
            if padded > count { memset(block.bytes.baseAddress! + count, 0, padded - count) }
            try block.write(padded, to: device)
            hash.update(bufferPointer: block.prefix(padded))
            written += padded
            progress(StickProgress(step: "Writing", fraction: min(1, Double(written) / total)))
        }
        let flushCache: UInt = 0x2000_6416  // DKIOCSYNCHRONIZECACHE, a macro Swift can't import
        if ioctl(device, flushCache) != 0, errno != ENOTTY, errno != ENOTSUP {
            throw Shell.posixError("The stick did not finish writing")
        }
        try verify(device, length: written, expected: hash.finalize(), progress: progress)
    }

    static func verify(_ device: Int32, length: Int, expected: SHA256.Digest, progress: ProgressHandler) throws {
        guard lseek(device, 0, SEEK_SET) == 0 else { throw Shell.posixError("Could not read the stick back") }
        let block = Block()
        var hash = SHA256()
        var done = 0
        while done < length {
            try Task.checkCancellation()
            let count = try block.fill(from: device, limit: min(Block.size, length - done))
            guard count > 0 else { throw StickError("The stick ended early while it was being checked.") }
            hash.update(bufferPointer: block.prefix(count))
            done += count
            progress(StickProgress(step: "Checking", fraction: Double(done) / Double(length)))
        }
        guard hash.finalize() == expected else {
            throw StickError("The stick doesn't match the image. It may be faulty: try another one.")
        }
    }
}
