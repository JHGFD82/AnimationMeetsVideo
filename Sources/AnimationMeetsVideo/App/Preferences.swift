import Foundation

/// What the app remembers between launches, by its `UserDefaults` key.
///
/// These are the person's, not the project's: they hold for every project
/// and live in the app's defaults, not in `project.json`. Each key used to
/// be a string literal at the view that read it, and some views read the
/// same key under the same literal twice. The Settings window and the
/// panels now name them here, so they can't drift apart.
enum Preferences {
    // MARK: Viewer

    /// A `PreviewQuality` raw value.
    static let previewQuality = "previewQuality"
    static let motionBlurInPreview = "motionBlurInPreview"
    /// Whether the viewer shows handles on the clip selected in the
    /// timeline (Show Handles, H). Off until asked for.
    static let viewerHandles = "viewerHandles"
    static let viewerGuides = "viewerGuides"
    /// Which edge of the external display its bar comes out of
    /// (`ExternalBarReveal.Edge`); the bottom until changed, clear of the
    /// menu bar.
    static let externalBarEdge = "externalBarEdge"
    /// The color paths are drawn in over the picture (see
    /// docs/pen-tool.md, "The path color"), as `#RRGGBB`; hot magenta
    /// until changed.
    static let penColor = "penColor"
    static let defaultPenColor = "#FF2DC8"
    /// The Subject Mask brush's width, in the timeline frame's pixels
    /// (`SubjectBrush`).
    static let subjectBrushSize = "subjectBrushSize"
    /// How far from a line the Trace tool finds it, in the timeline
    /// frame's pixels (`TraceTool.reaches`).
    static let traceReach = "traceReach"
    /// How tall the Mask Designer's card was last made.
    static let maskDesignerCardHeight = "maskDesignerCardHeight"
    /// The same for the Text Designer's.
    static let textDesignerCardHeight = "textDesignerCardHeight"
    /// The same for the Shape Designer's.
    static let shapeDesignerCardHeight = "shapeDesignerCardHeight"
    /// The same for the Waveform Designer's.
    static let waveformDesignerCardHeight = "waveformDesignerCardHeight"
    /// The same for the Color Designer's.
    static let colorDesignerCardHeight = "colorDesignerCardHeight"
    /// The same for the Transition Designer's.
    static let transitionDesignerCardHeight = "transitionDesignerCardHeight"
    /// The scope the Color Designer shows, a `ColorScope`.
    static let colorScope = "colorScope"
    /// Which side of the line a trace ends on: an `InkTrace.Edge`.
    static let traceEdge = "traceEdge"
    /// How faint a line may be to be traced, 0...1
    /// (`InkTrace.Tuning.sensitivity`).
    static let traceSensitivity = "traceSensitivity"
    /// How far a click of Trace moves onto a line, in points of the screen
    /// (`TraceTool.snaps`).
    static let traceClickSnap = "traceClickSnap"
    /// Whose lines Snap Mask to Lines looks at: a `LineSnapTool.Source`.
    static let snapLinesFrom = "snapLinesFrom"
    /// How loosely a lasso's line is followed, in pixels
    /// (`MaskDrawing.smoothings`).
    static let lassoSmoothing = "lassoSmoothing"
    /// The widest line traced, in pixels of a frame 1080 high.
    static let traceLineWidth = "traceLineWidth"

    // MARK: Timeline

    static let snapping = "snapping"
    /// Whether the timeline snaps, for a drag elsewhere that follows it.
    static var isSnapping: Bool { UserDefaults.standard.object(forKey: snapping) as? Bool ?? true }
    static let followsPlayhead = "followsPlayhead"
    static let clickOnBeats = "clickOnBeats"
    /// A `BeatMarkerChoices`: whose beats each timeline shows.
    static let beatMarkerLayers = "beatMarkerLayers"
    /// Whether the designers show the music's beats, which the Motion
    /// Designer snaps to as well. On unless turned off. Named for the
    /// Motion Designer, which had it first.
    static let designersShowBeats = "motionDesignerShowsBeats"
    /// Whether the motion designer's monitor shows the frame under the
    /// pointer as it moves over the lanes. On unless turned off, as on the
    /// timeline.
    static let motionDesignerSkimming = "motionDesignerSkimming"
    /// Whether the viewer shows the frame under the pointer as it moves
    /// over a graph editor's plot. On unless turned off, as on the
    /// timeline.
    static let graphEditorSkimming = "graphEditorSkimming"
    /// A `GraphTimeBasis` raw value: whether a retimed clip's graphs lay
    /// time out as the timeline plays it (the default) or as the clip
    /// stores it.
    static let keyframeGraphTimeBasis = "keyframeGraphTimeBasis"

    // MARK: Library

    /// The `LookRecipes.version` last written into the Presets folder.
    static let recipesInstalled = "recipesInstalled"

    /// A `ThumbnailInterval` raw value.
    static let thumbnailInterval = "browserThumbnailInterval"
    /// A `ThumbnailSize` raw value.
    static let thumbnailSize = "browserThumbnailSize"

    // MARK: Layout

    static let timelineHeight = "timelineHeight"
    /// The clip bin's drawer over the timeline: opened to stay, and how
    /// tall, which sizes its thumbnails.
    static let showsClipBin = "showsClipBin"
    static let clipBinHeight = "clipBinHeight"
    /// Where the scene splitter was put in the window, and how large
    /// (`WindowPopoverPlace`); empty or absent beside the browser.
    static let sceneSplitterPlace = "sceneSplitterPlace"
    /// Where its own window is on the displays, the same way; empty or
    /// absent while it is in the editor.
    static let sceneSplitterWindow = "sceneSplitterWindow"
    /// How tall the Beat Match and Motion Designer cards stand over the
    /// timeline (`DraftCard`), each kept on its own.
    static let beatMatchCardHeight = "beatMatchCardHeight"
    static let motionDesignerCardHeight = "motionDesignerCardHeight"
    /// How wide the settings beside the Pattern Designer's timeline are.
    static let patternDesignerSettingsWidth = "patternDesignerSettingsWidth"
    static let keyframeDesignerCardHeight = "keyframeDesignerCardHeight"
    static let browserWidth = "browserWidth"
    static let inspectorPanelWidth = "inspectorPanelWidth"
    static let effectsPanelWidth = "effectsPanelWidth"
    static let effectsLibraryWidth = "effectsLibraryWidth"
    /// How wide the timeline's column of layer names is, alone and while
    /// volume or parameter rows show (`NamesColumnWidths`).
    static let timelineNamesWidth = "timelineNamesWidth"
    static let timelineRowNamesWidth = "timelineRowNamesWidth"
    static let showsSidePanel = "showsSidePanel"
    static let sidePanelTab = "sidePanelTab"
    static let showsEffectsLibrary = "showsEffectsLibrary"
    static let effectsLibraryTab = "effectsLibraryTab"
    static let showsAudioMeter = "showsAudioMeter"
    /// Whether moves show where something went (`Design.Motion.allowsMoves`).
    static let interfaceMoves = "interfaceMoves"
    static var showsInterfaceMoves: Bool { UserDefaults.standard.object(forKey: interfaceMoves) as? Bool ?? true }
    /// An `EqualizerSpectrumMode` raw value: what an EQ's graph shows
    /// behind its curves.
    static let equalizerSpectrum = "equalizerSpectrum"
    /// The UID of the device the editor's sound plays out of; empty or
    /// absent for the system's default (see `AudioDevices`).
    static let playbackOutputDevice = "playbackOutputDevice"
    /// The UID of the device the beat tick plays out of; empty or absent
    /// for the same as the editor's sound.
    static let clickOutputDevice = "clickOutputDevice"
    /// Whether moving the playhead while paused, or skimming the timeline,
    /// plays the sound under it.
    static let scrubAudio = "scrubAudio"
    /// Whether the timeline's frame under the pointer shows in the viewer
    /// as the pointer moves over it, without moving the playhead. On
    /// unless turned off, as in the browser.
    static let timelineSkimming = "timelineSkimming"
    /// Whether keyframing a control puts it in its clip's rows in the
    /// timeline (see docs/parameter-rows.md). On unless turned off.
    static let addsKeyframedParameters = "addsKeyframedParameters"
    /// Whether the timeline hides every parameter row without forgetting
    /// them, for a compact timeline. Off unless turned on.
    static let hidesParameterRows = "hidesParameterRows"
    /// Whether Music clips are marked where their songs are sung
    /// (`ClipSungMarks`). On unless turned off, which also stops songs being
    /// listened to for it.
    static let marksSinging = "marksSinging"

    /// Whether keyframing a control puts it in the timeline's rows, as the
    /// defaults have it now.
    static var addsKeyframedParametersNow: Bool {
        UserDefaults.standard.object(forKey: addsKeyframedParameters) as? Bool ?? true
    }
    /// Whether a clip's frame under the pointer shows in the viewer as the
    /// pointer moves over its filmstrip in the browser.
    static let browserSkimming = "browserSkimming"
    /// Whether skimming a clip in the browser plays its sound under the
    /// pointer.
    static let browserSkimAudio = "browserSkimAudio"
    /// Whether the scene splitter is heard as it skims and plays. On
    /// unless turned off; its own switch, apart from the browser's.
    static let sceneSplitterSound = "sceneSplitterSound"
    /// Whether video put on a timeline from the browser comes with its
    /// sound muted (`TimelineClip.soundMuted`). Off unless turned on.
    static let browserMutesAddedSound = "browserMutesAddedSound"
    /// Whether the timeline plays while a take is recorded.
    static let recordWhilePlaying = "recordWhilePlaying"
    /// What takes are recorded from (see `RecordPopover`).
    static let recordingSource = "recordingSource"
    /// Whether movie exports carry each layer's stem after the mix
    /// (`ExportAudioTracks`).
    static let exportAudioTracks = "exportAudioTracks"
    /// Whether a ProRes 4444 export keeps transparency, rather than being
    /// drawn over black (`CompositionExporter.keepsTransparency`). Off
    /// unless turned on; other formats ignore it.
    static let exportKeepsTransparency = "exportKeepsTransparency"
    /// The `LoudnessTarget` exports are delivered at.
    static let exportLoudness = "exportLoudness"
    static let browserTab = "browserTab"
    /// The order of the browser's clips and timelines (`BrowserSort`).
    static let browserSort = "browserSort"
    /// Whether the Assets tab's keyword list is open under its filter bar.
    static let browserShowsKeywords = "browserShowsKeywords"
    /// A `TimelinesLayout` raw value: how the browser's Timelines tab is
    /// laid out.
    static let timelinesLayout = "timelinesLayout"
    static let timelineAreaLayout = "timelineAreaLayout"
    static let effectsPanelShowsKeyframeLanes = "effectsPanelShowsKeyframeLanes"

    // MARK: Scripting

    /// The path of the Python the person chose in Settings > Scripting;
    /// empty or absent for the one built into the app (see
    /// `PythonRuntime`).
    static let pythonInterpreter = "pythonInterpreter"
    /// Whether the Python Console panel is open.
    static let showsScriptConsole = "showsScriptConsole"
    /// The paths of the scripts last run with Run Script File…, newest
    /// first, as a JSON array.
    static let recentScriptFiles = "recentScriptFiles"

    // MARK: Effects

    /// Set for a recovery launch without effect packages from outside the
    /// app (`RecoveryLaunch`), as `open -a AnimationMeetsVideo --args
    /// -disableExternalEffects YES`; holding Shift at launch does the same.
    static let disableExternalEffects = "disableExternalEffects"

    // MARK: Projects

    /// `RecentProjects.stored`: the projects opened last, newest first,
    /// for File > Open Recent and the start sheet.
    static let recentProjects = "recentProjects"
    /// The projects open in windows, stored as `RecentProjects.stored`
    /// writes paths, for the next launch to open again.
    static let openProjects = "openProjects"
    /// Whether each edit is saved as soon as it lands, as Final Cut Pro
    /// does, rather than when Save is chosen. On unless turned off.
    static let savesAutomatically = "savesAutomatically"

    /// `savesAutomatically` as it is set, for code outside a view.
    static var isSavingAutomatically: Bool {
        UserDefaults.standard.object(forKey: savesAutomatically) as? Bool ?? true
    }

    /// Whether projects are backed up into the folder beside them
    /// (`ProjectBackups`). On unless turned off.
    static let backsUpProjects = "backsUpProjects"
    /// Minutes between a project's backups, while it changes.
    static let backupInterval = "backupIntervalMinutes"
    static let backupIntervals = [5, 15, 30, 60]

    /// The time between backups as it is set, for code outside a view;
    /// nil when backups are off.
    static var backupSpacing: Duration? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: backsUpProjects) as? Bool ?? true else { return nil }
        let minutes = defaults.object(forKey: backupInterval) as? Int ?? 15
        return .seconds(max(minutes, 1) * 60)
    }

    /// Everything about where the panels are and how big: their sizes,
    /// which are open and on which tab, and the timeline's areas.
    static let layoutKeys = [
        timelineHeight, showsClipBin, clipBinHeight, sceneSplitterPlace, sceneSplitterWindow, browserWidth, inspectorPanelWidth, effectsPanelWidth,
        showsSidePanel, sidePanelTab, showsEffectsLibrary, effectsLibraryTab,
        showsAudioMeter, browserTab, timelineAreaLayout, effectsPanelShowsKeyframeLanes,
        beatMatchCardHeight, motionDesignerCardHeight, keyframeDesignerCardHeight, patternDesignerSettingsWidth,
        effectsLibraryWidth, timelineNamesWidth, timelineRowNamesWidth,
    ]

    /// Puts the panels back as a first launch has them. Views read these
    /// through `@AppStorage`, which falls back to its default once the
    /// key is gone, so an open window rearranges at once.
    static func resetLayout(in defaults: UserDefaults = .standard) {
        for key in layoutKeys { defaults.removeObject(forKey: key) }
    }

    /// Whether any panel has been moved, resized, opened or closed.
    static func hasCustomLayout(in defaults: UserDefaults = .standard) -> Bool {
        layoutKeys.contains { defaults.object(forKey: $0) != nil }
    }
}
