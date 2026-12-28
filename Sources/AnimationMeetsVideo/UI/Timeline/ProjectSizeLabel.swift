import SwiftUI

/// How much the project takes on disk, in gigabytes, beside its name at
/// the start of the timeline header: a quiet readout in the timebase's
/// type, so it reads as a property of the project rather than a step of
/// the path. It measures the package itself, off the main thread, and
/// again every few seconds, as clip copies and renders land.
struct ProjectSizeLabel: View {
    private let packageURL: URL?
    @State private var bytes: Int64?

    /// Measures the package at `packageURL`.
    init(packageURL: URL) {
        self.packageURL = packageURL
    }

    /// Shows `bytes` as given (snapshots).
    init(bytes: Int64) {
        packageURL = nil
        _bytes = State(initialValue: bytes)
    }

    /// How long between measures: copies and renders grow the package
    /// in the background, which nothing here is told of.
    private static let interval = Duration.seconds(10)

    var body: some View {
        let text = bytes.map(PackageSize.text) ?? ""
        Text(text)
            .font(Design.Typeface.numericSmall)
            .foregroundStyle(Design.textTertiary)
            .lineLimit(1)
            .fixedSize()
            .help("What the project takes on disk: media copied into it, the ProRes copies of its clips, renders and analysis. Media left where it was imported from isn\u{2019}t counted.")
            .accessibilityLabel(text.isEmpty ? "" : "Project size \(text)")
            .accessibilityHidden(text.isEmpty)
            .task(id: packageURL) {
                guard let packageURL else { return }
                var size = PackageSize()
                while !Task.isCancelled {
                    let measured: Int64
                    (size, measured) = await Task.detached(priority: .utility) { [size] in
                        var size = size
                        let bytes = size.bytes(of: packageURL)
                        return (size, bytes)
                    }.value
                    if bytes != measured { bytes = measured }
                    try? await Task.sleep(for: Self.interval)
                }
            }
    }
}
