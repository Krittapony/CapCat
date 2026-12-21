import Foundation
import IOKit
import IOKit.ps

/// Live battery health and disk space, refreshed every 30 seconds.
@Observable
final class SystemMonitor {
    static let shared = SystemMonitor()

    struct Battery: Equatable {
        /// Current charge, 0–100.
        var charge: Int
        /// Remaining capacity vs. when new, 0–100.
        var health: Int?
        var cycles: Int?
        var maxCycles: Int?
        var isCharging: Bool
        var isPluggedIn: Bool
        /// Minutes until empty / full, when macOS has an estimate.
        var minutesRemaining: Int?
    }

    struct Disk: Equatable {
        var free: Int64
        var total: Int64
        var usedFraction: Double { total > 0 ? Double(total - free) / Double(total) : 0 }
    }

    /// nil on Macs without a battery.
    private(set) var battery: Battery?
    private(set) var disk: Disk?

    @ObservationIgnored private var timer: Task<Void, Never>?

    private init() {
        refresh()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.refresh()
            }
        }
    }

    func refresh() {
        let newBattery = Self.readBattery()
        if newBattery != battery { battery = newBattery }
        let newDisk = Self.readDisk()
        if newDisk != disk { disk = newDisk }
    }

    // MARK: - Readers

    private static func readBattery() -> Battery? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let info = properties?.takeRetainedValue() as? [String: Any],
              (info["BatteryInstalled"] as? Bool) ?? true else { return nil }

        let data = info["BatteryData"] as? [String: Any] ?? [:]
        // Health the way macOS reports "Maximum Capacity": full charge now vs. design capacity.
        var health: Int?
        if let design = data["DesignCapacity"] as? Int, design > 0,
           let full = (data["NominalChargeCapacity"] as? Int) ?? (data["FullChargeCapacity"] as? Int) {
            health = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        } else if let max = info["MaxCapacity"] as? Int, max <= 100 {
            health = max
        }

        let isCharging = info["IsCharging"] as? Bool ?? false
        let isPluggedIn = info["ExternalConnected"] as? Bool ?? false
        var minutes: Int?
        if let remaining = info["TimeRemaining"] as? Int, remaining > 0, remaining < 6000 {
            minutes = remaining
        }

        return Battery(
            charge: chargePercent() ?? (info["CurrentCapacity"] as? Int ?? 0),
            health: health,
            cycles: info["CycleCount"] as? Int,
            maxCycles: info["DesignCycleCount9C"] as? Int,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            minutesRemaining: minutes
        )
    }

    /// Charge from the power-source API, which matches the menu bar battery icon.
    private static func chargePercent() -> Int? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Int((Double(current) / Double(max) * 100).rounded())
        }
        return nil
    }

    private static func readDisk() -> Disk? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return Disk(free: free, total: Int64(total))
    }
}
