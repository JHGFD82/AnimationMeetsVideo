import CoreMedia
import SwiftUI

/// A search for an opening or ending to show, with what it found when that
/// is known already.
struct CreditsFinderTarget: Identifiable {
    let id = UUID()
    var search: CreditsSearch
    var results: [CreditsSearch.Result]?
}

/// Where else a marked opening or ending was found: each file's first and
/// last frame of it under the marked file's, to compare, and whether to
/// mark it. Only those that are surely the same footage start ticked, and
/// nothing is marked until Mark. See docs/credits.md.
struct CreditsFinderSheet: View {
    let search: CreditsSearch
    /// The series' files, by asset.
    let clips: [UUID: MediaClip]
    let onMark: ([MediaPiece]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var results: [CreditsSearch.Result]?
    @State private var ticked: Set<UUID>

    private static let pictureHeight: CGFloat = 40
    private static let checkboxWidth: CGFloat = 21

    init(target: CreditsFinderTarget, clips: [UUID: MediaClip], onMark: @escaping ([MediaPiece]) -> Void) {
        search = target.search
        self.clips = clips
        self.onMark = onMark
        _results = State(initialValue: target.results)
        _ticked = State(initialValue: Self.certain(target.results ?? []))
    }

    /// The files whose match is ticked to begin with.
    nonisolated static func certain(_ results: [CreditsSearch.Result]) -> Set<UUID> {
        Set(results.filter { $0.match?.isSameFootage == true }.map(\.id))
    }

    /// What there is to say of a match before marking it; nil for one that
    /// is the same footage.
    nonisolated static func caution(_ agreement: CreditsMatch.Agreement) -> String? {
        switch agreement {
        case .same: nil
        case .partly(let seconds): "Pictures differ at \(ClipsTabModel.clock(seconds))"
        case .soundOnly: "Same sound; pictures too still to compare"
        case .otherPictures: "Same sound over other pictures"
        }
    }

    private var found: [(clip: MediaClip, match: CreditsMatch)] {
        (results ?? []).compactMap { result in
            guard let clip = clips[result.id], let match = result.match else { return nil }
            return (clip, match)
        }
    }

    private func names(_ outcome: CreditsSearch.Result.Outcome) -> String {
        (results ?? []).filter { $0.outcome == outcome }.compactMap { clips[$0.id].map(Self.name) }.joined(separator: ", ")
    }

    private static func name(_ clip: MediaClip) -> String { clip.info.label ?? clip.name }

    var body: some View {
        let kind = search.kind.name.lowercased()
        let pieces = found.filter { ticked.contains($0.clip.id) }
            .map { MediaPiece(assetID: $0.clip.id, start: $0.match.range.start, end: $0.match.range.end) }
        SheetFrame(
            title: "Find \(search.kind.name) in Other Episodes",
            subtitle: "Marking one hides it there. Its footage is listed once, from the first episode that has it.",
            width: Design.SheetWidth.wide
        ) {
            if !search.isLongEnough {
                SheetCallout(.info, "This \(kind) is too short to be told apart. At least \(Int(CreditsMatcher.shortest)) seconds are needed.")
            } else if results == nil {
                HStack(spacing: Design.Space.step) {
                    ProgressView().controlSize(.small)
                    Text("Looking through \(search.candidates.count == 1 ? "1 file" : "\(search.candidates.count) files")…")
                        .font(Design.Typeface.body)
                        .foregroundStyle(Design.textSecondary)
                }
            } else {
                if let source = clips[search.source] {
                    SheetSection("Marked") {
                        // Its frames over those found, past their checkboxes.
                        row(source, range: search.range, caution: nil)
                            .padding(.leading, found.isEmpty ? 0 : Self.checkboxWidth)
                    }
                }
                if found.isEmpty {
                    SheetCallout(.info, "No other episode has this \(kind).")
                } else {
                    SheetSection("Found") { matches }
                }
                rest
            }
        } actions: {
            Button(pieces.isEmpty && found.isEmpty ? "Done" : "Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            if !found.isEmpty {
                Button(pieces.count == 1 ? "Mark 1 File" : "Mark \(pieces.count) Files") {
                    onMark(pieces)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(pieces.isEmpty)
            }
        }
        .task {
            guard results == nil, search.isLongEnough, let found = try? await search.run() else { return }
            ticked = Self.certain(found)
            results = found
        }
    }

    private var matches: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Design.Space.step) {
                ForEach(found, id: \.clip.id) { clip, match in
                    let caution = Self.caution(match.agreement)
                    Toggle(isOn: Binding(
                        get: { ticked.contains(clip.id) },
                        set: { if $0 { ticked.insert(clip.id) } else { ticked.remove(clip.id) } }
                    )) {
                        row(clip, range: match.range, caution: caution)
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: found.count <= 6)
    }

    /// The files with nothing to tick, and why.
    @ViewBuilder
    private var rest: some View {
        let groups = [
            ("Not found in", names(.notFound)), ("Marked as another already:", names(.alreadyMarked)), ("Not analyzed yet:", names(.notReady)),
        ].filter { !$0.1.isEmpty }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                ForEach(groups, id: \.0) { title, names in
                    Text("\(title) \(names)")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func row(_ clip: MediaClip, range: CMTimeRange, caution: String?) -> some View {
        let last = CMTimeSubtract(range.end, CMTime(seconds: 1 / max(clip.frameRate, 1), preferredTimescale: 90_000))
        return HStack(spacing: Design.Space.step) {
            picture(of: clip, at: range.start)
            picture(of: clip, at: last)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.name(clip))
                    .font(Design.Typeface.body)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                Text("\(ClipsTabModel.clock(range.start.seconds)) to \(ClipsTabModel.clock(range.end.seconds))")
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textSecondary)
                if let caution {
                    Text(caution)
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.statusWarning)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func picture(of clip: MediaClip, at time: CMTime) -> some View {
        FilmstripThumbnail(url: clip.url, time: clip.fileTime(forSourceTime: time), height: Self.pictureHeight)
            .frame(width: Self.pictureHeight * 16 / 9, height: Self.pictureHeight)
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
            .accessibilityHidden(true)
    }
}
