import Foundation
import IOKit

public struct Disk: Identifiable, Hashable, Sendable {
    public let id: String  // "disk7"
    public let name: String
    public let size: Int64
    public let blockSize: Int
    public let volumes: [String]
    /// Everything macOS may mount from this drive: "disk7s1", and "disk9" for an APFS container on it.
    let deviceIDs: [String]
    /// Changes whenever a drive is plugged in again, so a swapped stick is never mistaken for this one.
    let registryID: UInt64

    public var sizeText: String { size.formatted(.byteCount(style: .file)) }

    /// Nil unless this is a whole, physical, external, writable drive that macOS isn't running from.
    init?(info: [String: Any], list: [String: Any], startupStores: [String], registryID: UInt64?) {
        guard let id = info["DeviceIdentifier"] as? String,
            info["WholeDisk"] as? Bool == true,
            info["Internal"] as? Bool == false,
            info["WritableMedia"] as? Bool == true,
            let bus = info["BusProtocol"] as? String, bus != "Disk Image",
            info["VirtualOrPhysical"] as? String != "Virtual",
            let size = info["TotalSize"] as? Int64, size > 0,
            let registryID,
            !startupStores.contains(where: { Disk.belongs($0, to: id) })
        else { return nil }
        self.id = id
        self.size = size
        self.registryID = registryID
        name = info["MediaName"] as? String ?? "Unnamed drive"
        blockSize = info["DeviceBlockSize"] as? Int ?? 512

        var volumes: [String] = []
        var deviceIDs = [id]
        for entry in list["AllDisksAndPartitions"] as? [[String: Any]] ?? [] {
            let stores = (entry["APFSPhysicalStores"] as? [[String: Any]] ?? []).compactMap { $0["DeviceIdentifier"] as? String }
            guard let entryID = entry["DeviceIdentifier"] as? String,
                entryID == id || stores.contains(where: { Disk.belongs($0, to: id) })
            else { continue }
            deviceIDs.append(entryID)
            let parts = (entry["Partitions"] as? [[String: Any]] ?? []) + (entry["APFSVolumes"] as? [[String: Any]] ?? [])
            volumes += ([entry] + parts).compactMap { $0["VolumeName"] as? String }.filter { !$0.isEmpty }
        }
        self.volumes = volumes
        self.deviceIDs = deviceIDs
    }

    /// "disk7s1" belongs to "disk7", but "disk70" does not.
    static func belongs(_ device: String, to disk: String) -> Bool {
        device == disk || device.hasPrefix(disk + "s")
    }

    public static func external() throws -> [Disk] {
        let list = try Shell.diskutilPlist("list", "-plist")
        let startup = try Shell.diskutilPlist("info", "-plist", "/")
        let stores =
            (startup["APFSPhysicalStores"] as? [[String: Any]] ?? []).compactMap { $0["APFSPhysicalStore"] as? String }
            + [startup["ParentWholeDisk"] as? String].compactMap { $0 }
        return (list["WholeDisks"] as? [String] ?? []).compactMap { id in
            // A drive unplugged between the two calls is simply left out.
            guard let info = try? Shell.diskutilPlist("info", "-plist", id) else { return nil }
            return Disk(info: info, list: list, startupStores: stores, registryID: registryID(of: id))
        }
    }

    func isSameDrive(as other: Disk) -> Bool {
        id == other.id && name == other.name && size == other.size && registryID == other.registryID
    }

    /// Call right before anything destructive.
    func recheck(in current: [Disk]? = nil) throws {
        guard try (current ?? Disk.external()).contains(where: isSameDrive) else {
            throw StickError("The selected drive was unplugged or changed. Nothing was erased. Choose it again.")
        }
    }

    func holds(_ file: URL) throws -> Bool {
        var stats = statfs()
        guard statfs(file.path(percentEncoded: false), &stats) == 0 else { throw Shell.posixError("Could not read the image") }
        let device = withUnsafeBytes(of: stats.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            .replacing("/dev/", with: "")
        return deviceIDs.contains { Disk.belongs(device, to: $0) }
    }

    private static func registryID(of id: String) -> UInt64? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, id))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var entry: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(service, &entry) == KERN_SUCCESS ? entry : nil
    }

    /// Spotlight often holds a stick for a moment after it is plugged in, so this waits and tries again.
    /// Force only a drive that is about to be erased anyway.
    static func unmount(_ id: String, forceIfBusy: Bool) throws {
        for _ in 0..<5 {
            if (try? Shell.diskutil("unmountDisk", id)) != nil { return }
            try Task.checkCancellation()
            Thread.sleep(forTimeInterval: 2)
        }
        do {
            if forceIfBusy { try Shell.diskutil("unmountDisk", "force", id) } else { try Shell.diskutil("unmountDisk", id) }
        } catch {
            throw StickError("Another app is still using the stick. Close it, then try again.\n\n\(error.localizedDescription)")
        }
    }

    /// Never forces. Returns false if something keeps the drive busy.
    static func eject(_ id: String) -> Bool {
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 2) }
            if (try? Shell.diskutil("eject", id)) != nil { return true }
        }
        return false
    }
}
