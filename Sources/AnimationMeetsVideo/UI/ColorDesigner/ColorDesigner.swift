import AppKit
import CoreMedia
import SwiftUI

/// The Color Designer (docs/color-designer.md): a card along the bottom of
/// the editor, under the viewer it leaves working, for one clip's color.
/// Along the top, Play and a loop, the eyedropper, and the shot to match;
/// below, the viewer's picture on a scope (`ColorScopeView`), Lift, Gamma
/// and Gain as wheels (`ColorWheel`), and the settings of the clip's
/// corrections, one at a time, as the effects panel lists them
/// (`settings`).
struct ColorDesigner<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    /// The Color effect it opened on.
    let colorID: UUID
    let effects: EffectsPanelState
    let canvas: ViewerCanvasState
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// What the scope is of, given in place of the viewer's picture.
    var picture: ColorSample?
    /// The settings of one effect of the clip.
    @ViewBuilder let settings: (UUID) -> Settings

    @AppStorage(Preferences.colorScope) private var scope = ColorScope.waveform
    @State private var feed = ScopeFeed()
    @State private var reference: ScopeFeed.Reference?
    /// What is being worked out: a picture is being drawn for it.
    @State private var working: Task<Void, Never>?
    @State private var isWorking = false

    private var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }
    private var space: ProjectColorSpace { hud.project.timeline(id: key.timelineID)?.colorSpace ?? .rec709 }

    /// The Color effect the wheels work on: the one picked, or the one it
    /// opened on.
    private func wheeledColor(_ clip: TimelineClip) -> Effect? {
        clip.designedColor(picked: effects.selectedEffectID.flatMap { id in clip.effect(id: id)?.kind == .color ? id : nil } ?? colorID)
    }

    /// The correction whose settings show.
    private func shownCorrection(_ clip: TimelineClip) -> Effect? {
        let corrections = clip.corrections
        return corrections.first { $0.id == effects.selectedEffectID } ?? corrections.first { $0.id == colorID } ?? corrections.last
    }

    var body: some View {
        let clip = clip, color = clip.flatMap { wheeledColor($0) }, shown = clip.flatMap { shownCorrection($0) }
        VStack(spacing: 0) {
            EffectDesignerBar(hud: hud, tone: .colorDesigner, key: key, session: session) {
                if let clip { controls(clip, color, shown) }
            }
            HStack(spacing: 0) {
                ColorScopeView(feed: feed, space: space, scope: $scope)
                    .frame(minWidth: 250, idealWidth: 360, maxWidth: 400, maxHeight: .infinity)
                Groove(axis: .vertical)
                wheels(color)
                    .frame(minWidth: 330, idealWidth: 440, maxWidth: 500, maxHeight: .infinity)
                Groove(axis: .vertical)
                VStack(spacing: 0) {
                    corrections(clip?.corrections ?? [], shown)
                    Groove(axis: .horizontal)
                    if let shown {
                        settings(shown.id)
                            .id(shown.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("Add a correction to change this clip\u{2019}s color.")
                            .font(Design.Typeface.label)
                            .foregroundStyle(Design.textTertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.colorDesigner)
        .background { Follower(hud: hud, feed: feed) }
        .onAppear { if let picture { feed.show(picture) } }
        .onChange(of: scope, initial: true) { _, scope in feed.show(scope, in: space, beside: reference?.sample) }
        .onChange(of: space) { _, space in feed.show(scope, in: space, beside: reference?.sample) }
        .onChange(of: reference?.sample.id) { _, _ in feed.show(scope, in: space, beside: reference?.sample) }
        .onDisappear {
            feed.follow(nil)
            working?.cancel()
            canvas.colorPick = nil
        }
    }

    /// Has the feed follow the viewer. A view of its own, since it alone
    /// needs to know whether it plays.
    private struct Follower: View {
        let hud: KeyframeGraphHUDs
        let feed: ScopeFeed

        var body: some View {
            Color.clear
                .onChange(of: hud.playback.map { ObjectIdentifier($0) }, initial: true) { _, _ in feed.follow(hud.playback?.display) }
                .onChange(of: hud.playback?.isPlaying == true) { _, isPlaying in if !isPlaying { feed.refresh() } }
                .accessibilityHidden(true)
        }
    }

    // MARK: The bar

    @ViewBuilder private func controls(_ clip: TimelineClip, _ color: Effect?, _ shown: Effect?) -> some View {
        let use = PickedColorUse(shown), target = use == .whiteBalance ? color : shown
        Toggle(isOn: Binding(get: { canvas.colorPick != nil }, set: { on in
            if on { pickColor(for: use, target) } else { canvas.colorPick = nil }
        })) {
            Label(use.name, systemImage: "eyedropper")
        }
        .toggleStyle(.button)
        .disabled(target == nil)
        .help(help(use))
        Groove(axis: .vertical).frame(height: 18)
        referenceMenu
        Button("Match") { if let color { match(color) } }
            .disabled(reference == nil || color == nil || isWorking)
            .help("Set Lift, Gamma and Gain so that this shot\u{2019}s shadows, middle tones and highlights are the reference\u{2019}s, in each of red, green and blue")
        if isWorking { ProgressView().controlSize(.mini).accessibilityLabel("Reading the picture") }
    }

    private func help(_ use: PickedColorUse) -> String {
        switch use {
        case .whiteBalance: "Click something in the picture that should be gray or white, to set Color\u{2019}s Temperature and Tint so that it is"
        case .grayPoint: "Click something in the picture that should be gray, to set Gray Point\u{2019}s Make Gray"
        case .hue: "Click a color in the picture, to set the hue that Hue Range changes"
        }
    }

    private var referenceMenu: some View {
        let timeline = hud.project.timeline(id: key.timelineID)
        return Menu {
            ForEach(ShotSide.allCases) { side in
                Button(side.name) { if let shot = timeline?.shot(side, of: key.clipID) { take(shot, side) } }
                    .disabled(timeline?.shot(side, of: key.clipID) == nil)
            }
            Button("Picture Shown Now") { takeShown() }
                .disabled(feed.reading == nil)
            Divider()
            Button("No Reference") { reference = nil }
                .disabled(reference == nil)
        } label: {
            Text(reference.map { "Reference: \($0.name)" } ?? "Reference")
        }
        .fixedSize()
        .disabled(isWorking)
        .help("A picture to compare by, shown gray on the scopes, and to match. To take another shot, go to it and pick Picture Shown Now.")
        .accessibilityLabel("Reference")
        .accessibilityValue(reference?.name ?? "none")
    }

    // MARK: The wheels

    @ViewBuilder private func wheels(_ color: Effect?) -> some View {
        if let color {
            HStack(spacing: Design.Space.rail) {
                ForEach(WheelBalance.Wheel.allCases) { wheel in
                    ColorWheel(hud: hud, key: key, colorID: color.id, wheel: wheel)
                        .frame(maxWidth: 170)
                }
            }
            .padding(Design.Space.group)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(color.enabled ? 1 : 0.5)
        } else {
            VStack(spacing: Design.Space.step) {
                Text("The wheels work on a Color effect, and this clip has none.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .multilineTextAlignment(.center)
                Button("Add Color") { add(.color) }
            }
            .padding(Design.Space.group)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: The corrections

    private func corrections(_ list: [Effect], _ shown: Effect?) -> some View {
        HStack(spacing: Design.Space.close) {
            PanelMenuField(
                glyph: .symbol(shown?.kind.systemImage ?? "camera.filters"), name: "Correction", options: list.map { ($0.id, $0.displayName) },
                selection: shown?.id ?? colorID
            ) { effects.select(effect: $0) }
            Menu {
                ForEach(EffectKind.corrections, id: \.self) { kind in
                    Button { add(kind) } label: { Label(kind.name, systemImage: kind.systemImage) }
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.icon)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add another correction after the ones there are")
            .accessibilityLabel("Add Correction")
        }
        .padding(.horizontal, Design.Space.step)
        .frame(minHeight: 32)
    }

    /// After the last correction, so that it works on what they make of
    /// the picture and not on what the effects after them do.
    private func add(_ kind: EffectKind) {
        guard let clip else { return }
        let last = clip.corrections.last.flatMap { clip.effects.index(of: $0.id) }
        var added: UUID?
        hud.history?.nameNextStep("Add \(kind.name)")
        hud.onEdit { added = $0.addEffect(kind, toClip: key.clipID, in: key.timelineID, at: last.map { $0 + 1 }) }
        if let added { effects.select(effect: added) }
    }

    // MARK: The eyedropper

    /// The moment being worked on, in the timeline's time and the clip's.
    private var now: (timeline: CMTime, source: CMTime) {
        (hud.timelineTime(over: key, followingPlay: false), hud.sourceTime(of: key, followingPlay: false))
    }

    private func pickColor(for use: PickedColorUse, _ target: Effect?) {
        guard let target else { return }
        guard !use.controls(of: target).contains(where: { hud.isDriven($0, of: target.id, key) }) else {
            RefusalNotice.shared.tell(RefusalReason.drivenControl)
            return
        }
        if hud.playback?.isPlaying == true { hud.onTogglePlayback() }
        // Where this clip is what shows.
        if hud.playhead != now.timeline { hud.onSeek(now.timeline) }
        canvas.colorPick = ViewerCanvasState.ColorPick(prompt: use.prompt) { point in
            work(on: target.id) { reached, time in
                guard let color = reached.color(at: point) else {
                    RefusalNotice.shared.tell("This clip doesn\u{2019}t show there.")
                    return
                }
                set(use, color, on: target.id, at: time)
            }
        }
    }

    /// Reads the picture that reaches an effect now, and hands it on.
    private func work(on effectID: UUID, _ done: @escaping @MainActor (SubjectPicture, CMTime) -> Void) {
        let now = now, project = hud.project.placingFirst(before: effectID, ofClip: key.clipID, in: key.timelineID)
        guard let source = MaskPicture(before: effectID, ofClip: key.clipID, in: key.timelineID, of: project, copies: canvas.copies()) else { return }
        read { await source.image(at: now.timeline) } then: { done($0, now.source) }
    }

    /// One picture at a time, the last asked for.
    private func read(_ picture: @escaping @MainActor () async -> SubjectPicture?, then done: @escaping @MainActor (SubjectPicture) -> Void) {
        working?.cancel()
        isWorking = true
        working = Task { @MainActor in
            let made = await picture()
            guard !Task.isCancelled else { return }
            isWorking = false
            if let made { done(made) } else { RefusalNotice.shared.tell("The picture couldn\u{2019}t be read.") }
        }
    }

    private func set(_ use: PickedColorUse, _ color: SIMD3<Double>, on effectID: UUID, at time: CMTime) {
        let key = key
        var tried = hud.project
        let note = tried.setPicked(color, for: use, ofEffect: effectID, clip: key.clipID, in: key.timelineID, at: time)
        if tried != hud.project {
            hud.history?.nameNextStep(use.name)
            hud.onEdit { _ = $0.setPicked(color, for: use, ofEffect: effectID, clip: key.clipID, in: key.timelineID, at: time) }
        }
        if let note { RefusalNotice.shared.tell(note) }
    }

    // MARK: Matching

    /// The end of the shot before, or the start of the one after: what is
    /// seen right beside this one.
    private func take(_ shot: TimelineClip, _ side: ShotSide) {
        guard let timeline = hud.project.timeline(id: key.timelineID) else { return }
        let time = side == .before ? CMTimeMaximum(shot.startOffset, CMTimeSubtract(shot.endOffset, timeline.frameDuration)) : shot.startOffset
        let source = MaskPicture(ofTimeline: key.timelineID, of: hud.project, copies: canvas.copies())
        read { await source.image(at: timeline.snappedToFrame(time)) } then: {
            reference = ScopeFeed.Reference(name: side.name, sample: ColorSample($0))
        }
    }

    private func takeShown() {
        guard let sample = feed.reading?.sample, let timeline = hud.project.timeline(id: key.timelineID) else { return }
        reference = ScopeFeed.Reference(name: hud.playhead.timecode(frameRate: timeline.frameRate), sample: sample)
    }

    private func match(_ color: Effect) {
        guard let reference else { return }
        guard ![ControlKind.lift, .gamma, .gain].contains(where: { hud.isDriven($0, of: color.id, key) }) else {
            RefusalNotice.shared.tell(RefusalReason.drivenControl)
            return
        }
        let space = space
        work(on: color.id) { reached, time in
            let before = color.colorOps(before: [.lift, .gamma, .gain], at: time)
            guard let match = ShotMatch(ColorSample(reached), after: before, to: reference.sample, in: space) else {
                RefusalNotice.shared.tell("There is nothing in one of the pictures to match by.")
                return
            }
            hud.history?.nameNextStep("Match Shot")
            hud.onEdit { $0.setMatch(match, ofEffect: color.id, clip: key.clipID, in: key.timelineID, at: time) }
            AccessibilityNotification.Announcement("Matched to \(reference.name)").post()
        }
    }
}
