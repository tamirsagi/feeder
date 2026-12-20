import Foundation
import IOKit.pwr_mgt

/// Prevents the display and the system from sleeping while enabled.
/// Off at every launch on purpose: a forgotten toggle should not drain the battery.
@MainActor
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    @Published private(set) var isOn = false
    private var assertionID: IOPMAssertionID = 0

    func set(_ on: Bool) {
        guard on != isOn else { return }
        if on {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Feeder keep awake" as CFString,
                &assertionID)
            isOn = (result == kIOReturnSuccess)
        } else {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            isOn = false
        }
    }

    func toggle() { set(!isOn) }
}
