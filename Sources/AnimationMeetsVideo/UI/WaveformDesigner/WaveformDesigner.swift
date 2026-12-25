import CoreMedia
import SwiftUI

/// The Waveform Designer (docs/waveform-designer.md): a card along the
/// bottom of the editor, under the viewer it leaves working, for one
/// Waveform. Along the top, Play and a loop, what it listens to, and the
/// sound's loudest and quietest stretches to loop over; below, the sound
/// as it is heard now with the settings that depend on it dragged there
/// (`WaveformSoundChart`, `WaveformResponseChart`) and the other way of
/// looking at it (`WaveformOverviewChart`), the graphs and styles
/// drawn from it (`WaveformGallery`), and all the settings with their
/// keyframes, as the effects panel lists them (`settings`).
struct WaveformDesigner<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let waveID: UUID
    let effects: EffectsPanelState
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// The settings of one effect of the clip.
    @ViewBuilder let settings: (UUID) -> Settings

    @State private var listening = LatestWork<WaveformListening.Moment, WaveformListening> { WaveformListening($0) }
    @State private var tiles = LatestWork<WaveformTiles.Asked, WaveformTiles> { WaveformTiles($0) }
    @State private var tab = WaveformTiles.Tab.graphs
    /// The stretch being looked for.
    @State private var finding: WaveformStretch?

    private var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }

    var body: some View {
        let clip = clip, timeline = hud.project.timeline(id: key.timelineID)
        let wave = clip?.effects.first { $0.id == waveID && $0.kind == .waveform }
        VStack(spacing: 0) {
            if let clip, let timeline, let wave {
                let sound = hud.project.waveformSounds(for: clip, in: timeline)[waveID].flatMap { $0.sources.isEmpty ? nil : $0 }
                EffectDesignerBar(hud: hud, tone: .waveformDesigner, key: key, session: session) { controls(wave, sound, clip, timeline) }
                HStack(spacing: 0) {
                    charts(wave, hasSound: sound != nil)
                        .frame(minWidth: 280, idealWidth: 380, maxWidth: 420, maxHeight: .infinity)
                    Groove(axis: .vertical)
                    WaveformGallery(hud: hud, key: key, wave: wave, clip: clip, effects: effects, tiles: tiles.output, tab: $tab)
                        .frame(minWidth: 250, idealWidth: 300, maxWidth: 340, maxHeight: .infinity)
                    Groove(axis: .vertical)
                    settings(waveID)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background { Listener(hud: hud, key: key, sound: sound, tab: tab, listening: listening, tiles: tiles) }
            } else {
                EffectDesignerBar(hud: hud, tone: .waveformDesigner, key: key, session: session) { EmptyView() }
                Text("This waveform is no longer on the clip.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.waveformDesigner)
        .onChange(of: effects.selectedEffectID, initial: true) { _, picked in
            if picked == nil { effects.select(effect: waveID) }
        }
    }

    // MARK: The bar

    @ViewBuilder private func controls(_ wave: Effect, _ sound: WaveformSound?, _ clip: TimelineClip, _ timeline: Timeline) -> some View {
        let listening = wave.listensTo ?? .mix
        PanelMenuField(
            glyph: .symbol("ear"), name: "Listen To",
            options: hud.project.audioSourceOptions(current: listening, in: timeline).filter { $0.id != "none" }.map { ($0.id, $0.name) },
            selection: listening.optionID
        ) { listen(to: $0) }
        .frame(width: 180)
        .help("The sound it draws: the whole mix, one Sound or Music layer, or one clip, as heard")
        ForEach(WaveformStretch.allCases) { stretch in
            Button(stretch == .loudest ? "Loop Loudest" : "Loop Quietest") {
                if let sound { loop(stretch, of: sound, clip, timeline) }
            }
            .disabled(sound == nil || finding != nil)
            .help(stretch == .loudest
                ? "Loop the loudest two seconds under this clip, to see that nothing goes past the Height"
                : "Loop the quietest two seconds that aren\u{2019}t silent, to see that something still shows")
        }
        if finding != nil { ProgressView().controlSize(.mini).accessibilityLabel("Listening") }
    }

    private func listen(to option: String) {
        hud.history?.nameNextStep("Listen To")
        hud.onEdit { $0.editEffect(waveID, ofClip: key.clipID, in: key.timelineID) { $0.listensTo = AudioKeysSource(optionID: option) } }
    }

    /// Finds the stretch, off the main thread, and loops it.
    private func loop(_ stretch: WaveformStretch, of sound: WaveformSound, _ clip: TimelineClip, _ timeline: Timeline) {
        let limits = GraphLoopBar.limits(clip: clip, timeline: timeline)
        let start = limits.start.seconds, end = limits.end.seconds
        let length = min(2, end - start)
        finding = stretch
        Task {
            let found = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: WaveformListening.find(stretch, of: sound, from: start, to: end, length: length))
                }
            }
            finding = nil
            guard let found else {
                RefusalNotice.shared.tell("There is no sound under this clip to loop over.")
                return
            }
            hud.loop(from: CMTime(seconds: found, preferredTimescale: 96_000), to: CMTime(seconds: found + length, preferredTimescale: 96_000), over: key)
        }
    }

    // MARK: The sound

    @ViewBuilder private func charts(_ wave: Effect, hasSound: Bool) -> some View {
        if hasSound {
            let other = WaveformOverviewChart.Kind(beside: wave.choice(.waveMode, as: WaveformMode.self) ?? .wave)
            let hasResponse = wave.waveformShows(.waveRelease)
            GeometryReader { geometry in
                let showsBoth = geometry.size.height >= (hasResponse ? 220 : 140)
                // Smaller with three charts, whose large one is dragged on.
                let strip: CGFloat = hasResponse ? 36 : 56
                VStack(spacing: 0) {
                    // Both ways of looking at the sound, the one with
                    // nothing to set given up when the card is short.
                    if showsBoth {
                        chartTitle(other.name, ends: other.ends)
                        WaveformOverviewChart(kind: other, heard: listening.output)
                            .frame(height: strip)
                        Groove(axis: .horizontal)
                        chartTitle(other.other.name)
                    }
                    WaveformSoundChart(hud: hud, key: key, waveID: waveID, heard: listening.output)
                        .frame(maxHeight: .infinity)
                    if hasResponse {
                        Groove(axis: .horizontal)
                        WaveformResponseChart(hud: hud, key: key, waveID: waveID)
                            .frame(height: (geometry.size.height - (showsBoth ? strip + 40 : 0)) * 0.4)
                    }
                }
            }
            .background(Design.Surface.sunken.color)
        } else {
            Text("Nothing it listens to makes a sound. Pick another sound in Listen To, or add one to the timeline.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .multilineTextAlignment(.center)
                .padding(Design.Space.group)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A chart's name, between what its two ends are.
    private func chartTitle(_ name: String, ends: (String, String)? = nil) -> some View {
        HStack {
            Text(ends?.0 ?? "").frame(maxWidth: .infinity, alignment: .leading)
            Text(name).foregroundStyle(Design.textSecondary)
            Text(ends?.1 ?? "").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(Design.Typeface.micro)
        .foregroundStyle(Design.textTertiary)
        .lineLimit(1)
        .padding(.horizontal, Design.Space.group)
        .padding(.top, Design.Space.tight)
        .decorative()
    }

    /// Asks for what is heard now, as the time and the sound change. A view
    /// of its own, since it alone follows playing.
    private struct Listener: View {
        let hud: KeyframeGraphHUDs
        let key: KeyframeDesignerKey
        let sound: WaveformSound?
        let tab: WaveformTiles.Tab
        let listening: LatestWork<WaveformListening.Moment, WaveformListening>
        let tiles: LatestWork<WaveformTiles.Asked, WaveformTiles>

        var body: some View {
            let time = hud.timelineTime(over: key).seconds
            let moment = sound.map { WaveformListening.Moment(sound: $0, time: time) }
            // The tiles twice a second, which is plenty to compare by.
            let slower = sound.map { WaveformTiles.Asked(tab: tab, moment: .init(sound: $0, time: (time * 2).rounded() / 2)) }
            Color.clear
                .onChange(of: moment, initial: true) { _, moment in listening.want(moment) }
                .onChange(of: slower, initial: true) { _, asked in tiles.want(asked) }
                .accessibilityHidden(true)
        }
    }
}

/// The pictures of every graph, or of every style, drawn from a sound.
struct WaveformTiles: Sendable {
    enum Tab: Sendable { case graphs, styles }

    struct Asked: Equatable, Sendable {
        var tab: Tab
        var moment: WaveformListening.Moment
    }

    struct Style: Identifiable, Sendable {
        var name: String
        var effect: Effect

        var id: String { name }
    }

    static let styles: [Style] = LookRecipes.waveformStyles.compactMap { name, effects in effects.first.map { Style(name: name, effect: $0) } }

    var graphs: [WaveformGraph: WaveformPreview.Picture] = [:]
    var styles: [String: WaveformPreview.Picture] = [:]

    init(_ asked: Asked) {
        let moment = asked.moment
        switch asked.tab {
        case .graphs: graphs = Dictionary(uniqueKeysWithValues: WaveformGraph.allCases.map { ($0, WaveformPreview.picture(of: $0, at: moment)) })
        case .styles: styles = Dictionary(uniqueKeysWithValues: Self.styles.map { ($0.name, WaveformPreview.picture(ofStyle: $0.effect, at: moment)) })
        }
    }
}
