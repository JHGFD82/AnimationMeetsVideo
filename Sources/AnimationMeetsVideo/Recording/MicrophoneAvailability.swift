import Foundation

/// Whether this build may record from an input (a microphone or an
/// interface). `scripts/build-app.sh` turns it off on a Mac whose
/// security software (Cortex XDR) won't open the app signed with a
/// certificate: there it signs the app ad hoc, and macOS gives a rebuilt
/// ad-hoc app no sound from inputs, and no error
/// (code-review-notes.md, F134). It says so with `AMVMicrophoneOff` in
/// the app's Info.plist. Builds without it, `swift run` and the tests
/// included, record as before.
enum MicrophoneAvailability {
    /// The Info.plist key the build sets.
    static let infoKey = "AMVMicrophoneOff"

    /// What the record popover and a refused take say.
    static let offReason = "Recording from inputs is off in this build: it is signed ad hoc for this Mac's security software, and macOS gives a rebuilt ad-hoc app no microphone sound. Pick an app's sound instead."

    /// Why inputs can't be recorded from, or nil when they can.
    static func reason(info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        (info?[infoKey] as? Bool) == true ? offReason : nil
    }

    /// This build's: read once, as the Info.plist doesn't change.
    static let current = reason()
}
