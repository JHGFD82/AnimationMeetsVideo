import AppKit
import Observation
import SwiftUI

/// Manages a borderless window pinned to an external `NSScreen`'s full frame.
/// It can mirror the primary editor's playhead/selection ("synced") or carry
/// its own independent timeline/selection while editing the same shared
/// project ("independent") — a second display can act as a reference view
/// while edits from either window land in the one project.
///
/// Synced, the picture has the viewer's canvas over it (`ViewerCanvas`),
/// with the primary's timeline and selection and the editor's
/// `ViewerCanvasState`, so its handles and tools edit the selected clip as
/// the viewer's do, designers' included, and a drag on either display is
/// drawn on both. Its zoom and place are its own; Fit fills the screen.
@MainActor
@Observable
final class ExternalDisplayController {
    private var windowController: NSWindowController?
    @ObservationIgnored private weak var shownCanvas: ViewerCanvasState?

    var isActive: Bool { windowController != nil }

    func start(
        on screen: NSScreen,
        project: Binding<EditingProject>,
        projectState: ProjectState?,
        primaryTimelineID: Binding<UUID>,
        primarySelection: Binding<TimelineSelection?>,
        sharedPlayback: PlaybackModel,
        canvasState: ViewerCanvasState,
        musicUses: MusicUses,
        renderer: RenderScheduler,
        tapeScrubber: TapeScrubber?,
        analysis: AssetAnalysis,
        history: ProjectHistory?,
        undoManager: UndoManager?
    ) {
        stop()

        let window = KeyableBorderlessWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.setFrame(screen.frame, display: true)
        window.level = .normal
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.editorUndoManager = undoManager

        let content = ExternalViewerContent(
            project: project,
            primaryTimelineID: primaryTimelineID,
            primarySelection: primarySelection,
            sharedPlayback: sharedPlayback,
            canvasState: canvasState,
            musicUses: musicUses,
            analysis: analysis,
            onClose: { [weak self] in self?.stop() }
        )
        // Its own window, so the editor's environment doesn't reach it: a
        // drag held in either window is drawn in both, and one made here is
        // a step of the project's history.
        window.contentView = NSHostingView(
            rootView: content.environment(projectState).environment(\.projectHistory, history).environment(renderer).environment(tapeScrubber)
        )
        window.makeKeyAndOrderFront(nil)

        windowController = NSWindowController(window: window)
        shownCanvas = canvasState
        canvasState.isOnExternalDisplay = true
    }

    func stop() {
        windowController?.window?.orderOut(nil)
        windowController = nil
        shownCanvas?.isOnExternalDisplay = false
        shownCanvas = nil
    }
}

/// Borderless windows refuse key status by default, which would prevent the
/// viewer's canvas (and the independent editor surface) from reliably
/// receiving mouse/keyboard events.
private final class KeyableBorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The editor window's undo, which ⌘Z here undoes with: edits made in
    /// this window land in the same project and its history, and the
    /// window's own undo manager had nothing on it.
    weak var editorUndoManager: UndoManager?
    override var undoManager: UndoManager? { editorUndoManager ?? super.undoManager }
}

/// The external display's window: the synced picture with the viewer's
/// canvas, or a second editor, and over it a bar with the viewer's controls,
/// which hides after a moment (`ExternalBarReveal`).
struct ExternalViewerContent: View {
    @Binding var project: EditingProject
    @Binding var primaryTimelineID: UUID
    @Binding var primarySelection: TimelineSelection?
    let sharedPlayback: PlaybackModel
    let canvasState: ViewerCanvasState
    let musicUses: MusicUses
    let analysis: AssetAnalysis
    let onClose: () -> Void

    @State private var isSynced = true
    @State private var independentPlayback = PlaybackModel()
    @State private var independentTimelineID: UUID?
    @State private var independentSelection: TimelineSelection?
    /// The synced picture's zoom and place, this display's own. Fit fills
    /// the screen, with no margin.
    @State private var framing = ViewerFraming(fitMargin: 0)
    /// Stand-ins while the editor's surface isn't shown to follow (see
    /// `ViewerCanvasState.follow`).
    @State private var ownPlayhead = PlayheadState()
    @State private var ownEffects = EffectsPanelState()
    @State private var reveal = ExternalBarReveal()
    @State private var barHeight: CGFloat = 44
    @State private var height: CGFloat = 0
    @AppStorage(Preferences.externalBarEdge) private var barEdge = ExternalBarReveal.Edge.bottom
    @Environment(TapeScrubber.self) private var tapeScrubber: TapeScrubber?
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver

    /// VoiceOver has no pointer to bring the bar back with, so it stays.
    private var showsBar: Bool { reveal.isShown || hasVoiceOver }

    /// The primary's timeline with its music in it, as the editor shows it.
    private var shown: Binding<EditingProject> { $project[musicIn: musicUses.view(of: primaryTimelineID)] }
    private var timeline: Timeline? { shown.wrappedValue.timeline(id: primaryTimelineID) }
    private var hasContent: Bool { timeline?.hasClips ?? false }

    private var source: ViewerHandlesSource {
        ViewerHandlesSource(
            project: shown, timelineID: primaryTimelineID, selection: primarySelection,
            effectsState: canvasState.effects ?? ownEffects, playhead: canvasState.playhead ?? ownPlayhead,
            state: canvasState, designing: canvasState.designing
        )
    }

    var body: some View {
        Group {
            if isSynced {
                synced
            } else {
                TimelineEditorSurface(
                    project: $project,
                    timelineID: independentTimelineID ?? primaryTimelineID,
                    selectTimeline: { independentTimelineID = $0 },
                    selection: $independentSelection,
                    playback: independentPlayback,
                    analysis: analysis
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Synced, this window is a projection surface and stays pure
        // black; independent, it is a second editor, so it takes the same
        // fixed dark chrome as the main one.
        .background(isSynced ? Color.black : Design.Surface.base.color)
        .overlay(alignment: barEdge == .top ? .top : .bottom) { bar }
        .clipped()
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .onContinuousHover { phase in
            var next = reveal
            switch phase {
            case .active(let point): next.pointer(at: point.y, height: height, barHeight: barHeight, edge: barEdge)
            case .ended: next.pointer(at: nil, height: height, barHeight: barHeight, edge: barEdge)
            }
            if next != reveal { reveal = next }
        }
        .task {
            try? await Task.sleep(for: ExternalBarReveal.introduction)
            reveal.isIntroducing = false
        }
        .preferredColorScheme(.dark)
        .tint(Design.accent)
        .onAppear {
            if independentTimelineID == nil {
                independentTimelineID = primaryTimelineID
            }
        }
    }

    /// Kept in place while hidden, past the edge, so a tool under way (the
    /// tape's dial) isn't taken away.
    private var bar: some View {
        HStack(spacing: Design.Space.group) {
            Toggle("Sync with primary", isOn: $isSynced)
                .toggleStyle(.switch)
                .fixedSize()
            Groove(axis: .vertical).frame(height: 18)
            if isSynced {
                ViewerControls(
                    playback: sharedPlayback, hasContent: hasContent, frameRate: timeline?.frameRate ?? 24, handles: source,
                    tape: tapeScrubber.map { (sharedPlayback, $0.isMainTimeline) }, onPlay: { _ = togglePlay() },
                    onGo: { [source] in source.go(toFrame: $0) { time in
                        source.playhead.time = time
                        sharedPlayback.seek(to: time)
                    } }
                )
            } else {
                Spacer()
            }
            Groove(axis: .vertical).frame(height: 18)
            Button("Close") { onClose() }
                .buttonStyle(.bordered)
        }
        .font(Design.Typeface.body)
        .foregroundStyle(Design.textPrimary)
        .padding(.horizontal, Design.Space.rail)
        .padding(.vertical, Design.Space.group)
        .rail(.raised)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { barHeight = $0 }
        .offset(y: showsBar ? 0 : (barEdge == .top ? -1 : 1) * (barHeight + 2))
        .editorAnimation(Design.Motion.glide, value: showsBar)
        .accessibilityHidden(!showsBar)
    }

    private func togglePlay() -> Bool {
        guard hasContent else { return false }
        sharedPlayback.togglePlayback()
        return true
    }

    /// The primary's picture with the viewer's canvas over it, edge to edge.
    private var synced: some View {
        let frameSize = timeline?.frameSize ?? CGSize(width: 16, height: 9)
        return ZStack {
            Color.black
            FramedPicture(
                playback: sharedPlayback, frameRate: timeline?.frameRate ?? 24, frameSize: frameSize, framing: framing,
                showsEdge: false
            )
            ViewerCanvas(framing: framing, frameSize: frameSize, playback: sharedPlayback, handles: source, onPlay: togglePlay)
            ProcessingNotice(playback: sharedPlayback)
            ViewerFramingChips(framing: framing)
            SubjectMaskProgress()
        }
        .clipped()
        .ignoresSafeArea()
    }
}
