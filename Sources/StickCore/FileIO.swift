import CryptoKit
import Foundation

public struct StickProgress: Equatable, Sendable {
    public let step: String
    public let fraction: Double

    public init(step: String, fraction: Double) {
        self.step = step
        self.fraction = fraction
    }
}

public typealias ProgressHandler = @Sendable (StickProgress) -> Void

/// A page-aligned block, as raw devices and uncached reads need.
final class Block {
    static let size = 4 << 20
    let bytes = UnsafeMutableRawBufferPointer.allocate(byteCount: Block.size, alignment: 16384)
    deinit { bytes.deallocate() }

    /// Fills the block unless the file ends first. Returns the bytes read.
    func fill(from file: Int32, limit: Int = Block.size) throws -> Int {
        var count = 0
        while count < limit {
            let result = read(file, bytes.baseAddress! + count, limit - count)
            if result < 0 && errno == EINTR { continue }
            guard result >= 0 else { throw Shell.posixError("Reading failed") }
            if result == 0 { break }
            count += result
        }
        return count
    }

    func write(_ count: Int, to file: Int32) throws {
        var done = 0
        while done < count {
            let result = Darwin.write(file, bytes.baseAddress! + done, count - done)
            if result < 0 && errno == EINTR { continue }
            guard result > 0 else { throw Shell.posixError("Writing to the stick failed") }
            done += result
        }
    }

    func prefix(_ count: Int) -> UnsafeRawBufferPointer { UnsafeRawBufferPointer(rebasing: bytes[..<count]) }
}

func openFile(_ url: URL, _ flags: Int32) throws -> Int32 {
    let file = open(url.path(percentEncoded: false), flags | O_CLOEXEC, 0o644)
    guard file >= 0 else { throw Shell.posixError("Could not open \(url.lastPathComponent)") }
    _ = fcntl(file, F_NOCACHE, 1)
    return file
}

func sha256(of url: URL, onBytes: (Int) -> Void = { _ in }) throws -> SHA256.Digest {
    let file = try openFile(url, O_RDONLY)
    defer { close(file) }
    let block = Block()
    var hash = SHA256()
    while true {
        try Task.checkCancellation()
        let count = try block.fill(from: file)
        if count == 0 { return hash.finalize() }
        hash.update(bufferPointer: block.prefix(count))
        onBytes(count)
    }
}
