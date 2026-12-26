import Darwin
import Foundation

public struct StickError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

enum Shell {
    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        let out = Pipe()
        let err = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        try process.run()
        // shortcut: stderr is read after stdout, use two readers if a tool ever prints over 64 KB of errors
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let errors = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: errors + output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw StickError("\(URL(filePath: tool).lastPathComponent) \(arguments.first ?? "") failed: \(text)")
        }
        return output
    }

    @discardableResult
    static func diskutil(_ arguments: String...) throws -> Data {
        try run("/usr/sbin/diskutil", arguments)
    }

    static func diskutilPlist(_ arguments: String...) throws -> [String: Any] {
        let data = try run("/usr/sbin/diskutil", arguments)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw StickError("diskutil returned something unexpected.")
        }
        return plist
    }

    /// Opens a raw device for reading and writing, through the system password prompt when macOS requires it.
    static func openDevice(_ path: String) throws -> Int32 {
        let direct = open(path, O_RDWR | O_CLOEXEC)
        if direct >= 0 { return direct }
        guard errno == EACCES || errno == EPERM else { throw posixError("Could not open \(path)") }

        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw posixError("Could not ask for access") }
        defer { close(sockets[0]) }
        _ = fcntl(sockets[0], F_SETFD, FD_CLOEXEC)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/libexec/authopen")
        process.arguments = ["-stdoutpipe", "-o", String(O_RDWR), path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: false)
        do { try process.run() } catch {
            close(sockets[1])
            throw error
        }
        close(sockets[1])
        let descriptor = receiveDescriptor(from: sockets[0])
        process.waitUntilExit()
        guard let descriptor else { throw StickError("macOS did not give access to the drive. Nothing was written.") }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        return descriptor
    }

    /// authopen sends the open file as an SCM_RIGHTS message. Swift can't see the CMSG macros,
    /// so this reads the layout directly: 12-byte header (length, level, type), then the descriptor.
    static func receiveDescriptor(from socket: Int32) -> Int32? {
        var byte: UInt8 = 0
        var control = [Int32](repeating: 0, count: 8)
        let received = withUnsafeMutablePointer(to: &byte) { bytePointer in
            control.withUnsafeMutableBytes { controlBytes in
                var vector = iovec(iov_base: bytePointer, iov_len: 1)
                return withUnsafeMutablePointer(to: &vector) { vectorPointer in
                    var message = msghdr()
                    message.msg_iov = vectorPointer
                    message.msg_iovlen = 1
                    message.msg_control = controlBytes.baseAddress
                    message.msg_controllen = socklen_t(controlBytes.count)
                    var count: Int
                    repeat { count = recvmsg(socket, &message, 0) } while count < 0 && errno == EINTR
                    return count >= 0 && message.msg_controllen >= 16
                }
            }
        }
        guard received, control[0] == 16, control[1] == SOL_SOCKET, control[2] == SCM_RIGHTS, control[3] >= 0 else { return nil }
        return control[3]
    }

    static func posixError(_ what: String) -> StickError {
        StickError("\(what): \(String(cString: strerror(errno)))")
    }
}
