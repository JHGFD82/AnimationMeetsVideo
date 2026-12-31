import SwiftUI

/// The View menu's items: what the viewer shows and its zoom (see
/// docs/viewer-handles.md), the timeline's zoom and rows, and the panels.
///
/// The viewer's canvas takes its zoom keys itself before the menu
/// (`ViewerCanvas`), so they also work on the external display and ⌘= zooms
/// in as ⌘+ does; the timeline has the plain =, − and \, which it hears
/// itself, as H and the tools' keys are heard (`MenuKey`).
///
/// Its groups have no headings, unlike the other menus': each `Section`
/// brings a separator before and after it, and in this menu, partly the
/// system's own, the doubled ones were drawn.
struct ViewCommands: Commands {
    @ObservedObject private var openProjects = OpenProjects.shared
    @FocusedValue(\.viewerActions) private var viewer
    @FocusedValue(\.timelineActions) private var timeline
    @FocusedValue(\.timelineMenuState) private var state

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            if openProjects.hasAny {
                ViewerMenuItems(actions: viewer)
                Divider()
                TimelineViewMenuItems(actions: timeline, state: state)
                Divider()
                PanelMenuItems()
                Divider()
            }
        }
    }
}

struct ViewerMenuItems: View {
    let actions: ViewerActions?
    @AppStorage(Preferences.viewerHandles) private var showsHandles = false
    @AppStorage(Preferences.viewerGuides) private var showsGuides = true

    var body: some View {
        Toggle("Show Handles", isOn: Binding(get: { showsHandles }, set: { on in MenuKey.unlessTyped { showsHandles = on } }))
            .menuKey("h")
            .help("Show handles on the clip selected in the timeline")
        Toggle("Show Guides", isOn: $showsGuides)
            .help("Show the guides in the viewer. Drag one out from the viewer's edge; drag it off to remove it.")
        Menu("Guides") {
            ForEach(TimelineGuide.Axis.allCases, id: \.self) { axis in
                Button("New \(axis.name) Guide") {
                    showsGuides = true
                    actions?.guides?.add(axis)
                }
            }
            Divider()
            Button("Clear Guides") { actions?.guides?.clear() }
                .disabled(actions?.guides?.hasGuides != true)
        }
        .disabled(actions?.guides == nil)
        Menu("Viewer Tool") {
            ForEach(ViewerTool.allCases) { tool in
                // A tool picked again goes back to the arrow, as its key
                // does.
                Toggle(tool.name, isOn: Binding(
                    get: { actions?.canvas?.tool == tool },
                    set: { on in MenuKey.unlessTyped { actions?.canvas?.pick(on ? tool : .arrow) } }
                ))
                .menuKey(tool.key.map { KeyEquivalent($0.letter) }, modifiers: tool.key?.shift == true ? .shift : [])
                .help(tool.help)
                .disabled(actions?.canvas?.offers(tool) == false)
            }
        }
        .disabled(actions?.canvas == nil)
        Divider()
        Button("Zoom In") { actions?.framing.zoomIn() }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(actions == nil)
        Button("Zoom Out") { actions?.framing.zoomOut() }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(actions == nil)
        Button("Zoom to Fit") { actions?.framing.fit() }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(actions?.framing.isFit ?? true)
        Button("Center") { actions?.framing.centerFrame() }
            .keyboardShortcut("0", modifiers: [.command, .shift])
            .disabled(actions?.framing.isCentered ?? true)
    }
}

struct TimelineViewMenuItems: View {
    let actions: TimelineActions?
    let state: TimelineMenuState?
    @AppStorage(Preferences.timelineAreaLayout) private var layout = TimelineAreaLayout()
    @AppStorage(Preferences.hidesParameterRows) private var hidesParameterRows = false

    private func offers(_ item: KeyPath<TimelineMenuState, Bool>) -> Bool { state.offers(item, with: actions) }

    var body: some View {
        Menu("Timeline Zoom") {
            Button("Zoom In") { MenuKey.unlessTyped { actions?.zoomIn() } }
                .menuKey("=")
                .disabled(!offers(\.canZoomIn))
            Button("Zoom Out") { MenuKey.unlessTyped { actions?.zoomOut() } }
                .menuKey("-")
                .disabled(!offers(\.canZoomOut))
            Button("Zoom to Fit") { MenuKey.unlessTyped { actions?.zoomToFit() } }
                .menuKey("\\")
                .disabled(!offers(\.canZoomOut))
        }
        Menu("Timeline Rows") { rows }
    }

    /// The rows the timeline in front can have: a pattern has no sound, and
    /// one picture no time for a loop or sections.
    @ViewBuilder
    private var rows: some View {
        if state?.isOnePicture != true {
            Toggle("Loop Row", isOn: $layout.showsLoop)
            Toggle("Sections Row", isOn: $layout.showsSections)
        }
        ForEach(TimelineAreaLayout.order.filter { state?.absentAreas.contains($0) != true }) { kind in
            Toggle("\(kind.name) Layers", isOn: Binding(
                get: { layout.isShown(kind) },
                set: { layout.setShown(kind, $0) }
            ))
        }
        Divider()
        Button("Show or Hide Volume") { MenuKey.unlessTyped { actions?.toggleVolumeRows() } }
            .menuKey("l", modifiers: .shift)
            .disabled(actions == nil)
            .help("The volume of the selected clip\u{2019}s layer, or of every layer with sound when nothing is selected")
        Toggle("Parameter Rows", isOn: Binding(get: { !hidesParameterRows }, set: { hidesParameterRows = !$0 }))
        filter("Only Animated Parameters", .animated)
            .menuKey("u")
        // Pressing U twice, which no shortcut can say.
        filter("Only Changed Parameters", .changed)
            .help("Press U twice")
    }

    private func filter(_ name: String, _ filter: ParameterRowFilter) -> some View {
        Toggle(name, isOn: Binding(
            get: { actions?.parameterFilter == filter },
            set: { on in MenuKey.unlessTyped { actions?.setParameterFilter(on ? filter : nil) } }
        ))
        .disabled(actions == nil)
    }
}

/// The panels round the viewer and the timeline, as their buttons in the
/// headers show and hide them.
struct PanelMenuItems: View {
    @AppStorage(Preferences.browserTab) private var browserTab = BrowserTab.clips
    @AppStorage(Preferences.showsSidePanel) private var showsSidePanel = true
    @AppStorage(Preferences.sidePanelTab) private var sideTab = SidePanelTab.inspector
    @AppStorage(Preferences.showsEffectsLibrary) private var showsEffectsLibrary = false
    @AppStorage(Preferences.showsAudioMeter) private var showsMeter = false
    @AppStorage(Preferences.showsClipBin) private var showsClipBin = false
    /// Set while the window in front designs a pattern.
    @FocusedValue(\.patternActions) private var patternActions

    var body: some View {
        Menu("Browser") {
            let offered = BrowserTab.offered(designingPattern: patternActions != nil)
            ForEach(BrowserTab.allCases) { tab in
                Toggle(tab.title, isOn: Binding(
                    get: { offered.contains(browserTab) ? browserTab == tab : tab == offered.first }, set: { _ in browserTab = tab }
                ))
                .disabled(!offered.contains(tab))
            }
        }
        Toggle("Inspector", isOn: Binding(
            get: { showsSidePanel && sideTab == .inspector },
            set: { on in
                showsSidePanel = on
                if on { sideTab = .inspector }
            }
        ))
        Toggle("Clip Bin", isOn: $showsClipBin)
            .help("Open the drawer over the timeline that keeps clips until they are used")
        // Off, it goes back to the inspector, as Shift-E does.
        Toggle("Effects", isOn: Binding(
            get: { showsSidePanel && sideTab == .effects },
            set: { on in
                if on { showsSidePanel = true }
                sideTab = on ? .effects : .inspector
            }
        ))
        .menuKey("e", modifiers: .shift)
        Toggle("Effects Library", isOn: $showsEffectsLibrary)
        Toggle("Audio Meter", isOn: $showsMeter)
        Button("Reset Panel Layout") { Preferences.resetLayout() }
            .help("Put every panel back to its first-launch size and place")
    }
}
