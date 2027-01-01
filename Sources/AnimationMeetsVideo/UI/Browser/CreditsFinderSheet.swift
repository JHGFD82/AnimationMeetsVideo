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
    /// The rows found that are selected, to tick together.
    @State private var selected = SelectionSet<UUID>()
    /// The row the arrow keys go on from.
    @State private var cursor: UUID?
    @FocusState private var isListFocused: Bool
    /// Which of `rest` list their files, by title.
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
                .help("Mark the stretch found in each file ticked")
            }
        }
        .task {
            guard findings == nil, search.isLongEnough, let found = try? await search.run() else { return }
            ticked = Self.certain(found.results)
            findings = found
        }
    }

    /// Rows select as in the Assets tab (clicks with Shift and Command, the
    /// arrow keys), and a checkbox clicked on one selected, or Space, ticks
    /// all that are selected.
    private var matches: some View {
        let order = found.map(\.clip.id)
        return VStack(alignment: .leading, spacing: Design.Space.step) {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(found, id: \.clip.id) { clip, match in
                            foundRow(clip, match: match, order: order)
                        }
                    }
                }
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
                .focusable()
                .focused($isListFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .space]) { press in
                    if press.key == .space {
                        guard let first = selected.items.first else { return .ignored }
                        // All on unless they are: the same for each, however mixed.
                        tick(first, !selected.items.isSubset(of: ticked))
                        return .handled
                    }
                    guard !order.isEmpty else { return .ignored }
                    let by = press.key == .upArrow ? -1 : 1
                    let from = cursor.flatMap(order.firstIndex(of:)) ?? (by > 0 ? -1 : order.count)
                    let next = order[(from + by).clamped(between: 0, and: order.count - 1)]
                    selected.click(next, press.modifiers.contains(.shift) ? .extend : .only, in: order)
                    cursor = next
                    scroller.scrollTo(next)
                    return .handled
                }
            }
            // The rows' highlight reaches past what is above; they line up.
            .padding(.horizontal, -Design.Space.tight)
            HStack(spacing: Design.Space.step) {
                Button("Tick All") { ticked = Set(order) }
                    .help("Mark every file listed")
                Button("Untick All") { ticked = [] }
                    .help("Mark none of them, to tick only a few")
                Text("Shift- or Command-click rows to tick several together.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
            }
            .controlSize(.small)
        }
    }

    private func foundRow(_ clip: MediaClip, match: CreditsMatch, order: [UUID]) -> some View {
        let id = clip.id, isSelected = selected.contains(id)
        let ids = isSelected ? selected.items : [id]
        return HStack(spacing: 0) {
            Toggle(Self.name(clip), isOn: Binding(get: { ticked.contains(id) }, set: { tick(id, $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: Self.checkboxWidth, alignment: .leading)
            row(clip, range: match.range, caution: Self.caution(match.agreement))
                .contentShape(Rectangle())
                .onTapGesture {
                    selected.click(id, .current, in: order)
                    cursor = id
                    isListFocused = true
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction(named: isSelected ? "Deselect" : "Select") { selected.click(id, .toggle, in: order) }
        }
        .padding(.horizontal, Design.Space.tight)
        .padding(.vertical, 3)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                    .fill(Design.accent.opacity(0.25))
            }
        }
        .contextMenu {
            Button(ids.count == 1 ? "Tick" : "Tick \(ids.count) Files") { ticked.formUnion(ids) }
            Button(ids.count == 1 ? "Untick" : "Untick \(ids.count) Files") { ticked.subtract(ids) }
        }
    }

    private func tick(_ id: UUID, _ on: Bool) {
        ticked = Self.ticking(id, on, selected: selected.items, ticked: ticked)
    }

    /// What is ticked once the checkbox of `id` is set: it alone, or all
    /// that are selected when it is among them.
    nonisolated static func ticking(_ id: UUID, _ on: Bool, selected: Set<UUID>, ticked: Set<UUID>) -> Set<UUID> {
        let ids = selected.contains(id) ? selected : [id]
        return on ? ticked.union(ids) : ticked.subtracting(ids)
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
