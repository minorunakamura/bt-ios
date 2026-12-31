import Foundation

// Which paragraphs of a page may be translated now.
public enum TranslationPolicy: Sendable {
    case wholePage
    // Those in view and those in the look-ahead range.
    case nearView
    case nothing

    // The strictest reason wins.
    public init(thermalState: ProcessInfo.ThermalState, isLowPowerMode: Bool, isInBackground: Bool) {
        if isInBackground || thermalState == .critical {
            self = .nothing
        } else if isLowPowerMode || thermalState == .serious {
            self = .nearView
        } else {
            self = .wholePage
        }
    }
}
