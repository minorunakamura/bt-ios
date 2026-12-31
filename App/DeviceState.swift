import Foundation
import Network

// The only places that read these. The launch arguments of a debug build can set them (README).
func currentThermalState() -> ProcessInfo.ThermalState {
    #if DEBUG
    if let state = DebugLaunch.thermalState { return state }
    #endif
    return ProcessInfo.processInfo.thermalState
}

func currentLowPowerMode() -> Bool {
    #if DEBUG
    if let isLowPowerMode = DebugLaunch.isLowPowerMode { return isLowPowerMode }
    #endif
    return ProcessInfo.processInfo.isLowPowerModeEnabled
}

// In bytes, for a download. nil: unknown.
func currentFreeSpace() -> Int64? {
    #if DEBUG
    if let freeSpace = DebugLaunch.freeSpace { return freeSpace }
    #endif
    return try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        .volumeAvailableCapacityForImportantUsage
}

// Whether data costs, as on a cellular connection or a personal hotspot. A view that reads it follows its changes.
@MainActor func currentIsExpensive() -> Bool {
    #if DEBUG
    if let isExpensive = DebugLaunch.connection.isExpensive { return isExpensive }
    #endif
    return Connection.shared.isExpensive
}

@MainActor
@Observable
private final class Connection {
    static let shared = Connection()

    private(set) var isExpensive = false
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            MainActor.assumeIsolated { self.isExpensive = path.isExpensive }
        }
        monitor.start(queue: .main)
    }
}
