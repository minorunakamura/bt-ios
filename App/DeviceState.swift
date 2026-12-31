import Foundation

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
