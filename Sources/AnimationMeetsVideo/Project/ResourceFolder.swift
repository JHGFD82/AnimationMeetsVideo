import Foundation

/// The folders of `Resources` that Package.swift copies into the app's
/// resource bundle.
enum ResourceFolder {
    /// The folder called `name`. In the app the bundle is in
    /// Contents/Resources (scripts/build-app.sh puts it there); built by
    /// SwiftPM, beside the executable.
    static func url(_ name: String) -> URL? {
        let bundleName = "AnimationMeetsVideo_AnimationMeetsVideo.bundle"
        if let resources = Bundle.main.resourceURL, let bundle = Bundle(url: resources.appending(path: bundleName)) {
            return bundle.url(forResource: name, withExtension: nil)
        }
        return Bundle.module.url(forResource: name, withExtension: nil)
    }
}
