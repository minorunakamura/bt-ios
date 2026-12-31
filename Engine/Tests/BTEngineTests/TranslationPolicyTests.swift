import Foundation
import Testing

@testable import BTEngine

@Test(arguments: [
    (ProcessInfo.ThermalState.nominal, false, false, TranslationPolicy.wholePage),
    (.fair, false, false, .wholePage),
    (.serious, false, false, .nearView),
    (.critical, false, false, .nothing),
    (.nominal, true, false, .nearView),
    (.nominal, false, true, .nothing),
    // The strictest wins.
    (.critical, true, false, .nothing),
    (.serious, true, true, .nothing),
])
func policyFollowsHeatLowPowerModeAndBackground(
    thermalState: ProcessInfo.ThermalState, isLowPowerMode: Bool, isInBackground: Bool, policy: TranslationPolicy
) {
    #expect(TranslationPolicy(thermalState: thermalState, isLowPowerMode: isLowPowerMode, isInBackground: isInBackground) == policy)
}
