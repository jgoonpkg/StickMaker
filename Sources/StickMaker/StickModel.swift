import Foundation
import Observation
import StickCore

@MainActor @Observable
final class StickModel {
    enum Phase {
        case ready
        case working(StickProgress)
        case finished(String)
        case failed(String)
    }

    private(set) var image: URL?
    private(set) var kind: ImageKind?
    private(set) var imageProblem: String?
    private(set) var isReadingImage = false
    private(set) var disks: [Disk] = []
    private(set) var disksProblem: String?
    private(set) var phase = Phase.ready
    var diskSelection: Disk?
    var sha256 = ""
    private var job: Task<Bool, Error>?

    var isWorking: Bool { if case .working = phase { true } else { false } }
    var canStart: Bool { image != nil && kind != nil && diskSelection != nil && !isWorking && !isReadingImage }

    func choose(_ url: URL) async {
        image = url
        kind = nil
        imageProblem = nil
        phase = .ready
        isReadingImage = true
        defer { isReadingImage = false }
        do { kind = try await Task.detached { try ImageKind.detect(url) }.value } catch { imageProblem = error.localizedDescription }
    }

    func refreshDisks() async {
        guard !isWorking else { return }
        do {
            disks = try await Task.detached { try Disk.external() }.value
            disksProblem = nil
        } catch {
            disks = []
            disksProblem = error.localizedDescription
        }
        // Compares the whole drive, so a swapped stick is never left selected.
        if let selected = diskSelection, !disks.contains(selected) { diskSelection = nil }
    }

    /// `disk` is the one named in the warning the user just accepted.
    func start(on disk: Disk) async {
        guard canStart, let image, let kind else { return }
        phase = .working(StickProgress(step: "Preparing", fraction: 0))
        let hash = sha256
        let (updates, continuation) = AsyncStream.makeStream(of: StickProgress.self, bufferingPolicy: .bufferingNewest(1))
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Making a bootable stick")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let job = Task.detached {
            defer { continuation.finish() }
            return try StickJob.run(image: image, kind: kind, disk: disk, sha256: hash) { continuation.yield($0) }
        }
        self.job = job
        var touched = false
        for await progress in updates {
            touched = touched || !["Preparing", "Checking the download"].contains(progress.step)
            phase = .working(progress)
        }
        do {
            let ejected = try await job.value
            phase = .finished(
                ejected
                    ? "Every byte was checked against the image. You can unplug the stick."
                    : "Every byte was checked against the image, but something is still using the stick. Eject it in Finder before you unplug it."
            )
        } catch {
            let reason = error is CancellationError ? "Cancelled." : error.localizedDescription
            phase = .failed(touched ? "\(reason)\n\nThe stick is incomplete. Don't use it until you make it again." : reason)
        }
        self.job = nil
        await refreshDisks()
    }

    func cancel() { job?.cancel() }
}
