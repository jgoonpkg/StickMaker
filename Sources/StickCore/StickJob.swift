import Foundation

public enum StickJob {
    /// Erases `disk` and writes a verified copy of `image`. Returns false if the stick is fine but could not be ejected.
    public static func run(image: URL, kind: ImageKind, disk: Disk, sha256 expected: String, progress: @escaping ProgressHandler) throws
        -> Bool
    {
        let expected = expected.filter { !$0.isWhitespace }.lowercased()
        let size = Int64(try image.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard try !disk.holds(image) else { throw StickError("The image is stored on this stick. Move it to your Mac first.") }
        guard size <= disk.size else { throw StickError("This stick is too small for the image.") }

        if !expected.isEmpty {
            var done = 0
            let digest = try StickCore.sha256(of: image) {
                done += $0
                progress(StickProgress(step: "Checking the download", fraction: Double(done) / Double(max(1, size))))
            }
            guard digest.map({ String(format: "%02x", $0) }).joined() == expected else {
                throw StickError("The image doesn't match that SHA-256. Nothing was erased. Download it again.")
            }
        }

        switch kind {
        case .raw:
            try RawWriter.write(image, to: disk.id, blockSize: disk.blockSize, recheck: { try disk.recheck() }, progress: progress)
        case .windows:
            try ImageKind.withMounted(image) { root in
                try WindowsWriter.checkFits(WindowsWriter.files(in: root), diskSize: disk.size)
                try WindowsWriter.write(from: root, to: disk.id, recheck: { try disk.recheck() }, progress: progress)
            }
        }
        progress(StickProgress(step: "Ejecting", fraction: 1))
        return Disk.eject(disk.id)
    }
}
