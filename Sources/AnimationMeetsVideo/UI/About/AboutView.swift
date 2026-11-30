import AppKit
import SwiftUI

/// App > About Animation Meets Video: the app's name and version, and the
/// notices of the software the built-in Python includes (OpenSSL, SQLite
/// and the rest; `PythonNotices`), each license's text a click away. It
/// replaces the standard About panel, which has no room for them.
struct AboutView: View {
    static let windowID = "about"
    static let appName = "Animation Meets Video"

    let bundled: PythonNotices.Bundled
    let version: String?
    @State private var selection: PythonNotices.Notice.ID?

    init(bundled: PythonNotices.Bundled = PythonNotices.bundled(), version: String? = AboutView.bundleVersion) {
        self.bundled = bundled
        self.version = version
        if case .notices(let notices) = bundled {
            _selection = State(initialValue: notices.notices.first?.id)
        }
    }

    /// "Version 0.1 (1)", from the app's Info.plist; nil without one, as
    /// under `swift run`.
    static var bundleVersion: String? {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return nil }
        if let build = info?["CFBundleVersion"] as? String, build != short {
            return "Version \(short) (\(build))"
        }
        return "Version \(short)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.group) {
            header
            Divider()
            acknowledgements
        }
        .padding(Design.Space.sheet)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 460, idealHeight: 560)
        .background(Design.Surface.floating.color)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: Design.Space.group) {
            Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                Text(Self.appName)
                    .font(Design.Typeface.display)
                    .foregroundStyle(Design.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let version {
                    Text(version)
                        .font(Design.Typeface.body)
                        .foregroundStyle(Design.textSecondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private var acknowledgements: some View {
        Text("Acknowledgements")
            .font(Design.Typeface.title)
            .foregroundStyle(Design.textPrimary)
            .accessibilityAddTraits(.isHeader)
        switch bundled {
        case .notices(let notices):
            Text(introduction(notices))
                .font(Design.Typeface.body)
                .foregroundStyle(Design.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: Design.Space.group) {
                List(notices.notices, selection: $selection) { notice in
                    row(notice)
                }
                .scrollContentBackground(.hidden)
                .background(Design.Surface.sunken.color)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
                .frame(width: 210)
                .accessibilityLabel("Software included")
                licenseText(notices.notices.first { $0.id == selection })
            }
        case .noBuiltInPython:
            message("This build has no built-in Python, so it includes no other software that needs a notice here.")
        case .missing:
            message("The notices of the software the built-in Python includes are missing from this copy of the app. Download it again to restore them.")
        }
    }

    private func introduction(_ notices: PythonNotices) -> String {
        let python = notices.heading.map { $0.split(separator: " ").prefix(2).joined(separator: " ") } ?? "Python"
        return "Scripts and expressions run on a built-in \(python), which includes the software below. Pick one to read the license it is used under."
    }

    private func row(_ notice: PythonNotices.Notice) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(notice.name)
                .font(Design.Typeface.bodyEmphasis)
                .foregroundStyle(Design.textPrimary)
            if !notice.usedBy.isEmpty {
                Text(notice.usedBy.joined(separator: ", "))
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityHint(notice.usedBy.isEmpty ? "" : "Used by the Python modules " + notice.usedBy.joined(separator: ", "))
        .help(notice.usedBy.isEmpty ? notice.file : "\(notice.file), used by \(notice.usedBy.joined(separator: ", "))")
    }

    private func licenseText(_ notice: PythonNotices.Notice?) -> some View {
        ScrollView {
            Text(notice?.text ?? "Pick an item to see its license.")
                .font(Design.Typeface.numericSmall)
                .foregroundStyle(notice == nil ? Design.textTertiary : Design.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(Design.Space.step)
        }
        .background(Design.Surface.well.color)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
        .accessibilityLabel(notice.map { "License of \($0.name)" } ?? "License")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(Design.Typeface.body)
            .foregroundStyle(Design.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
