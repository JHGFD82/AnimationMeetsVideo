import CoreMedia
import SwiftUI

/// A search for an opening or ending to show, with what it found when that
/// is known already.
struct CreditsFinderTarget: Identifiable {
    let id = UUID()
    var search: CreditsSearch
    var findings: CreditsSearch.Findings?
}

/// Where else a marked opening or ending was found: each file's first and
/// last frame of it under the marked file's, to compare, and whether to
/// mark it. Only those that are surely the same footage start ticked, and
/// nothing is marked until Mark. See docs/credits.md.
struct CreditsFinderSheet: View {
    let search: CreditsSearch
    /// The series' files, by asset.
    let clips: [UUID: MediaClip]
    /// Where to mark it, by file.
    let onMark: ([UUID: [CMTimeRange]]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var findings: CreditsSearch.Findings?
    @State private var ticked: Set<UUID>
    @State private var opened: Set<String>

    private static let pictureHeight: CGFloat = 40
    private static let checkboxWidth: CGFloat = 21

    init(target: CreditsFinderTarget, clips: [UUID: MediaClip], opened: Set<String> = [], onMark: @escaping ([UUID: [CMTimeRange]]) -> Void) {
        search = target.search
        self.clips = clips
        self.onMark = onMark
        _opened = State(initialValue: opened)
        _findings = State(initialValue: target.findings)
        _ticked = State(initialValue: Self.certain(target.findings?.results ?? []))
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

    private var results: [CreditsSearch.Result]? { findings?.results }
    /// Where the file it is looked for from has it.
    private var range: CMTimeRange { findings?.range ?? search.range }

    private var found: [(clip: MediaClip, match: CreditsMatch)] {
        (results ?? []).compactMap { result in
            guard let clip = clips[result.id], let match = result.match else { return nil }
            return (clip, match)
        }
    }

    private func clips(_ outcome: CreditsSearch.Result.Outcome) -> [MediaClip] {
        (results ?? []).filter { $0.outcome == outcome }.compactMap { clips[$0.id] }
    }

    private static func name(_ clip: MediaClip) -> String { clip.info.label ?? clip.name }

    var body: some View {
        let kind = search.kind.name.lowercased()
        let marks = found.filter { ticked.contains($0.clip.id) }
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
                        row(source, range: range, caution: nil)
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
            Button(found.isEmpty ? "Done" : "Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            if !found.isEmpty {
                Button(marks.count == 1 ? "Mark 1 File" : "Mark \(marks.count) Files") {
                    var ranges = Dictionary(uniqueKeysWithValues: marks.map { ($0.clip.id, search.parts(at: $0.match.range)) })
                    // Marked again itself where the others showed more of it.
                    if range != search.range { ranges[search.source] = [range] }
                    onMark(ranges)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(marks.isEmpty)
            }
        }
        .task {
            guard findings == nil, search.isLongEnough, let found = try? await search.run() else { return }
            ticked = Self.certain(found.results)
            findings = found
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

    /// The files with nothing to tick, and why: by name when few, else how
    /// many, opening to which.
    @ViewBuilder
    private var rest: some View {
        let groups = [("Not found in", clips(.notFound)), ("Marked as another already:", clips(.alreadyMarked)), ("Not analyzed yet:", clips(.notReady))]
            .filter { !$0.1.isEmpty }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                ForEach(groups, id: \.0) { title, clips in
                    let names = Self.episodes(clips)
                    if clips.count <= Self.mostNamed {
                        Text("\(title) \(names)")
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        let isOpen = opened.contains(title)
                        HStack(spacing: Design.Space.tight) {
                            DisclosureChevron(isExpanded: isOpen, label: "which \(clips.count) files") {
                                if isOpen { opened.remove(title) } else { opened.insert(title) }
                            }
                            Text("\(title) \(clips.count) files")
                        }
                        if isOpen {
                            Text(names)
                                .lineLimit(6)
                                .fixedSize(horizontal: false, vertical: true)
                                .help(names)
                                .padding(.leading, 12 + Design.Space.tight)
                        }
                    }
                }
            }
            .font(Design.Typeface.label)
            .foregroundStyle(Design.textSecondary)
        }
    }

    /// The most files named without opening a list of them.
    private static let mostNamed = 3

    /// Files by season, episodes one after another as a run: "S01 E06, E08;
    /// S02 E02–E05". Those without an episode go by name.
    nonisolated static func episodes(_ clips: [MediaClip]) -> String {
        var parts: [String] = []
        var season: Int?
        var isInSeason = false
        var run: (first: Int, last: Int)?
        func text(_ run: (first: Int, last: Int)) -> String {
            let first = MediaInfo.episodeLabel(run.first)
            return run.first == run.last ? first : "\(first)–\(MediaInfo.episodeLabel(run.last))"
        }
        func endRun() {
            guard let ended = run else { return }
            run = nil
            if isInSeason {
                parts[parts.count - 1] += ", \(text(ended))"
            } else {
                parts.append([season.map(MediaInfo.seasonLabel), text(ended)].compactMap { $0 }.joined(separator: " "))
                isInSeason = true
            }
        }
        for clip in clips {
            guard let episode = clip.info.episode else {
                endRun()
                isInSeason = false
                parts.append(clip.info.label ?? clip.name)
                continue
            }
            if clip.info.season != season {
                endRun()
                isInSeason = false
                season = clip.info.season
            }
            if let last = run?.last, episode == last + 1 {
                run?.last = episode
            } else {
                endRun()
                run = (episode, episode)
            }
        }
        endRun()
        return parts.joined(separator: "; ")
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
                // How long it is first; where it is matters less.
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.step) {
                    Text(ClipsTabModel.clock(range.duration.seconds))
                        .font(Design.Typeface.numeric)
                        .foregroundStyle(Design.textPrimary)
                        .accessibilityLabel("\(ClipsTabModel.clock(range.duration.seconds)) long")
                    Text("\(ClipsTabModel.clock(range.start.seconds)) to \(ClipsTabModel.clock(range.end.seconds))")
                        .font(Design.Typeface.micro.monospacedDigit())
                        .foregroundStyle(Design.textTertiary)
                }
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
