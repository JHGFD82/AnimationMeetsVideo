import AVFoundation
import AppKit
import SwiftUI

/// The app's Settings window (⌘,): how the editor behaves for every
/// project. What belongs to one project is in File > Project Settings.
///
/// Each setting here is also where it is used — the viewer's options
/// menu, the timeline's view options, the library's thumbnail popover —
/// so it can be changed without leaving the work. This is where all of
/// them can be found at once, and the only place to put the panels back.
/// Both read the same `Preferences` keys, so a change in either shows in
/// the other at once.
struct SettingsView: View {
    enum Tab: String, Hashable {
        case viewer, timeline, sound, library, projects, scripting, layout
    }

    @AppStorage("settingsTab") private var tab = Tab.viewer

    var body: some View {
        TabView(selection: $tab) {
            ViewerSettings()
                .tabItem { Label("Viewer", systemImage: "play.rectangle") }
                .tag(Tab.viewer)
            TimelineSettings()
                .tabItem { Label("Timeline", systemImage: "timeline.selection") }
                .tag(Tab.timeline)
            SoundSettings()
                .tabItem { Label("Sound", systemImage: "speaker.wave.2") }
                .tag(Tab.sound)
            LibrarySettings()
                .tabItem { Label("Browser", systemImage: "photo.on.rectangle") }
                .tag(Tab.library)
            ProjectsSettings()
                .tabItem { Label("Projects", systemImage: "externaldrive") }
                .tag(Tab.projects)
            ScriptingSettings()
                .tabItem { Label("Scripting", systemImage: "chevron.left.forwardslash.chevron.right") }
                .tag(Tab.scripting)
            LayoutSettings()
                .tabItem { Label("Layout", systemImage: "rectangle.3.group") }
                .tag(Tab.layout)
        }
        .frame(width: Design.SheetWidth.standard)
        .background(Design.Surface.floating.color)
        .preferredColorScheme(.dark)
        .tint(Design.accent)
    }
}

/// One tab's options, laid out as the dialogs lay theirs out.
private struct SettingsPane<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.group + 2) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Design.Space.sheet)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Viewer

private struct ViewerSettings: View {
    @AppStorage(Preferences.previewQuality) private var quality = PreviewQuality.auto
    @AppStorage(Preferences.motionBlurInPreview) private var motionBlur = true
    @AppStorage(Preferences.externalBarEdge) private var barEdge = ExternalBarReveal.Edge.bottom

    var body: some View {
        SettingsPane {
            SheetSection("Preview") {
                SheetRow("Quality") {
                    Picker("Preview quality", selection: $quality) {
                        ForEach(PreviewQuality.allCases) { quality in
                            Text(quality.label).tag(quality)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SheetNote("Auto draws full size when paused and as large as keeps up while playing. Export always draws full size.")
                SheetRow("Motion blur", alignment: .center) {
                    Toggle("Draw in the viewer", isOn: $motionBlur)
                }
                SheetNote("Off, the viewer draws frames without motion blur, which is quicker. Export and background renders always draw it.")
            }
            SheetSection("External Display") {
                SheetRow("Controls") {
                    Picker("External display controls", selection: $barEdge) {
                        ForEach(ExternalBarReveal.Edge.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SheetNote("The viewer's controls show there for a moment when the display is turned on, then hide. Move the pointer to that edge of the screen to bring them back.")
            }
        }
    }
}

// MARK: - Timeline

private struct TimelineSettings: View {
    @AppStorage(Preferences.snapping) private var snapping = true
    @AppStorage(Preferences.followsPlayhead) private var followsPlayhead = true
    @AppStorage(Preferences.timelineSkimming) private var skimming = true
    @AppStorage(Preferences.addsKeyframedParameters) private var addsKeyframed = true
    @AppStorage(Preferences.hidesParameterRows) private var hidesRows = false
    @AppStorage(Preferences.clickOnBeats) private var clickOnBeats = false
    @AppStorage(ClickToneSettings.frequencyKey) private var frequency = ClickToneSettings.defaultFrequency
    @AppStorage(ClickToneSettings.volumeKey) private var volume = ClickToneSettings.defaultVolume
    /// Made on the first preview: a tick needs an audio engine, and most
    /// visits here never play one.
    @State private var tick: BeatClickPlayer?

    var body: some View {
        SettingsPane {
            SheetSection("Editing") {
                SheetRow("Snapping", alignment: .center) {
                    Toggle("Snap edges", isOn: $snapping)
                        .accessibilityHint("Edges snap to clips, the playhead and beat markers")
                }
                SheetNote("Edges snap to clips, the playhead and beat markers. N turns it on and off.")
                SheetRow("Playback", alignment: .center) {
                    Toggle("Follow the playhead", isOn: $followsPlayhead)
                }
                SheetNote("When zoomed in, the view turns a page each time playback runs off its edge.")
                SheetRow("Skimming", alignment: .center) {
                    Toggle("Show the frame under the pointer", isOn: $skimming)
                }
                SheetNote("While paused, moving the pointer over the timeline shows its frames in the viewer, and the playhead stays put. Space plays from there. Also in the Playback menu.")
                SheetRow("Parameters", alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Add parameters to the timeline when keyframed", isOn: $addsKeyframed)
                        Toggle("Hide parameter rows", isOn: $hidesRows)
                    }
                }
                SheetNote("An effect's control gets a row under its layer once it has keyframes, or from Show in Timeline in its menu. Turning adding off keeps the rows already shown; hiding them keeps them for later.")
            }
            Groove()
            SheetSection("Beat tick") {
                SheetRow("Timeline", alignment: .center) {
                    Toggle("Tick on beats while playing", isOn: $clickOnBeats)
                }
                SheetRow("Sound", alignment: .top) {
                    ClickToneControls(frequency: $frequency, volume: $volume, onPreview: preview)
                }
                SheetNote("The same tick plays in Beat Match. Downbeats play an octave higher.")
            }
        }
    }

    private func preview() {
        let player = tick ?? BeatClickPlayer(player: AVPlayer())
        tick = player
        player.frequency = frequency
        player.volume = Float(volume)
        player.preview()
    }
}

// MARK: - Sound

private struct SoundSettings: View {
    @AppStorage(Preferences.playbackOutputDevice) private var playbackDevice = ""
    @AppStorage(Preferences.clickOutputDevice) private var clickDevice = ""
    @AppStorage(Preferences.scrubAudio) private var scrubAudio = true
    @AppStorage(Preferences.browserSkimAudio) private var browserSkimAudio = true
    @AppStorage(Preferences.browserSkimming) private var browserSkimming = true
    @State private var list = AudioDeviceList()

    var body: some View {
        SettingsPane {
            SheetSection("Output") {
                SheetRow("Playback", alignment: .center) {
                    devicePicker("Playback output", selection: $playbackDevice, automatic: "System Default")
                }
                SheetRow("Beat tick", alignment: .center) {
                    devicePicker("Beat tick output", selection: $clickDevice, automatic: "Same as Playback")
                }
                SheetNote("Play the timeline on the room's speakers and the tick only in your headphones, say. A device that is unplugged plays out of the system's default until it is back.")
            }
            Groove()
            SheetSection("Scrubbing") {
                SheetRow("Timeline", alignment: .center) {
                    Toggle("Play the sound under the playhead as it moves", isOn: $scrubAudio)
                }
                SheetNote("While paused, dragging or stepping the playhead, or skimming, plays a moment of the mix at each place it stops. Also Scrub Audio in the Playback menu.")
                SheetRow("Browser", alignment: .center) {
                    Toggle("Play a clip's sound as it is skimmed", isOn: $browserSkimAudio)
                        .disabled(!browserSkimming)
                }
                SheetNote("Skimming a filmstrip plays a moment of the clip's own sound at each frame, while skimming is on (Browser tab). Also in the browser's view options.")
            }
        }
    }

    /// The devices to choose from, with the automatic choice first and a
    /// chosen device that is unplugged kept, marked, so it isn't lost.
    private func devicePicker(_ label: String, selection: Binding<String>, automatic: String) -> some View {
        Picker(label, selection: selection) {
            Text(automatic).tag("")
            Divider()
            ForEach(list.devices) { device in
                Text(device.name).tag(device.uid)
            }
            if !selection.wrappedValue.isEmpty, !list.devices.contains(where: { $0.uid == selection.wrappedValue }) {
                Text("Unplugged Device").tag(selection.wrappedValue)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 280, alignment: .leading)
    }
}

// MARK: - Library

private struct LibrarySettings: View {
    @AppStorage(Preferences.thumbnailInterval) private var interval = ThumbnailInterval.all
    @AppStorage(Preferences.thumbnailSize) private var size = ThumbnailSize.medium
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @AppStorage(Preferences.browserMutesAddedSound) private var mutesAddedSound = false

    var body: some View {
        SettingsPane {
            SheetSection("Skimming") {
                SheetRow("Browser", alignment: .center) {
                    Toggle("Show the frame under the pointer", isOn: $skimming)
                }
                SheetNote("Moving the pointer over a clip shows its frames in the viewer. Off, click a clip to show the frame clicked. Also in the browser's view options.")
            }
            Groove()
            SheetSection("Thumbnails") {
                SheetRow("Size") {
                    Picker("Thumbnail size", selection: $size) {
                        ForEach(ThumbnailSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SheetRow("One every") {
                    Picker("Time per thumbnail", selection: $interval) {
                        ForEach(Array(ThumbnailInterval.allCases.reversed())) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SheetNote("More thumbnails show more of each clip, as a filmstrip, and take longer to draw.")
            }
            Groove()
            SheetSection("Adding to a Timeline") {
                SheetRow("Sound", alignment: .center) {
                    Toggle("Mute a video's sound when it is added", isOn: $mutesAddedSound)
                }
                SheetNote("The clip keeps its sound, muted: unmute it from the clip's menu, or detach it and it plays on a sound layer of its own. Also in the browser's view options.")
            }
        }
    }
}

// MARK: - Projects

private struct ProjectsSettings: View {
    @AppStorage(Preferences.savesAutomatically) private var savesAutomatically = true
    @AppStorage(Preferences.backsUpProjects) private var backsUp = true
    @AppStorage(Preferences.backupInterval) private var backupMinutes = 15

    var body: some View {
        SettingsPane {
            SheetSection("Saving") {
                SheetRow("Projects", alignment: .center) {
                    Toggle("Save after every change", isOn: $savesAutomatically)
                        .accessibilityHint("Each edit is written to the project as soon as it is made")
                }
                SheetNote(savesAutomatically
                    ? "Each edit is written to the project a moment after it is made, as Final Cut Pro saves, so there is nothing to remember to save. A drag is saved when it ends. Undo still steps back through every edit."
                    : "The project is written only when you choose Save. Closing a window or quitting asks about unsaved changes, and an autosave in the project's Backups folder is offered back after a crash.")
            }
            Groove()
            SheetSection("Backups") {
                SheetRow("Backups", alignment: .center) {
                    Toggle("Back up projects", isOn: $backsUp)
                        .accessibilityHint("Keeps copies of each open project in a folder beside it")
                }
                SheetRow("Every", alignment: .center) {
                    Picker("Back up every", selection: $backupMinutes) {
                        ForEach(Preferences.backupIntervals, id: \.self) { minutes in
                            Text(minutes < 60 ? "\(minutes) minutes" : "hour").tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Back up every")
                }
                .disabled(!backsUp)
                SheetNote("While a project changes, a backup of it (its edits, the media copied into it and what was learned about each file) goes into \u{201C}\(ProjectBackups.folderName)\u{201D} beside it, in a folder named for the project, and the newest \(ProjectBackups.kept) are kept. Unchanged files are cloned from the backup before, so after the first one each costs only what changed, but backups don't survive the project's disk failing. Double-click a backup to make a new project from it, beside the original, which is left as it is.")
            }
        }
    }
}

// MARK: - Scripting

/// Which Python runs scripts and expressions: the one built into the app,
/// or one of the person's own, so their packages can be imported (see
/// docs/python-scripting.md, "Which Python").
private struct ScriptingSettings: View {
    @AppStorage(Preferences.pythonInterpreter) private var chosenPath = ""
    @State private var builtInVersion: PythonVersion?
    @State private var chosenVersion: PythonVersion?

    private enum Choice: Hashable { case builtIn, chosen, choose }

    var body: some View {
        SettingsPane {
            SheetSection("Python") {
                SheetRow("Interpreter", alignment: .center) {
                    Picker("Python interpreter", selection: choice) {
                        Text(verbatim: builtInTitle).tag(Choice.builtIn)
                        if !chosenPath.isEmpty {
                            Text(verbatim: chosenTitle).tag(Choice.chosen)
                        }
                        Divider()
                        Text("Choose\u{2026}").tag(Choice.choose)
                    }
                    .labelsHidden()
                    .frame(maxWidth: 320, alignment: .leading)
                    .accessibilityHint(note)
                }
                SheetNote(note)
            }
            Groove()
            SheetSection("Allowed code") {
                SheetRow("This Mac", alignment: .center) {
                    Button("Forget Allowed Code") { CodeApproval.shared.forgetAll() }
                        .disabled(CodeApproval.shared.isEmpty)
                        .help("Ask again before any script or expression from a project runs")
                        .accessibilityHint("Scripts and expressions from projects ask again before they run")
                }
                SheetNote("Python that came with a project from somewhere else runs only once you allow it here. Forgetting asks again for every script and expression you allowed, and for the projects whose scripts you let run.")
            }
        }
        .task(id: chosenPath) { await readVersions() }
    }

    private var choice: Binding<Choice> {
        Binding(
            get: { chosenPath.isEmpty ? .builtIn : .chosen },
            set: { picked in
                switch picked {
                case .builtIn: chosenPath = ""
                case .chosen: break
                case .choose: chooseInterpreter()
                }
            }
        )
    }

    private var builtInTitle: String {
        if let builtInVersion { return "Built In (Python \(builtInVersion))" }
        return PythonRuntime.builtInInterpreter == nil ? "Built In (not in this build)" : "Built In"
    }

    private var chosenTitle: String {
        let name = (chosenPath as NSString).abbreviatingWithTildeInPath
        return chosenVersion.map { "\(name) (Python \($0))" } ?? name
    }

    private var note: String {
        if !chosenPath.isEmpty, chosenVersion == nil {
            return "That Python doesn't run or doesn't answer, so scripts and expressions use the built-in one until it does."
        }
        if chosenPath.isEmpty, PythonRuntime.builtInInterpreter == nil {
            return "This build of the app has no Python of its own: the app bundle that scripts/build-app.sh makes does. Choose one, 3.11 or later, or set AMV_PYTHON."
        }
        return "Scripts and expressions run on this Python. The built-in one has only the standard library; choose your own, 3.11 or later, to import packages you have installed, such as NumPy. Expressions give the same keyframes on every Mac only on the same Python."
    }

    private func readVersions() async {
        // A helper running on the Python chosen before is ended by the
        // next run, which starts on this one (`PythonHelper.connect`).
        if let builtIn = PythonRuntime.builtInInterpreter {
            builtInVersion = await PythonRuntime.version(of: builtIn)
        } else {
            builtInVersion = nil
        }
        chosenVersion = chosenPath.isEmpty ? nil : await PythonRuntime.version(of: URL(filePath: chosenPath))
    }

    private func chooseInterpreter() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = URL(filePath: "/usr/local/bin")
        panel.prompt = "Use"
        panel.message = "Choose a Python interpreter, 3.11 or later: python3 in a virtual environment's bin folder, or one installed with Homebrew or from python.org."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            guard let version = await PythonRuntime.version(of: url) else {
                return showProblem("\u{201C}\(url.lastPathComponent)\u{201D} didn't run as Python.")
            }
            guard version.isSupported else {
                return showProblem("That is Python \(version). Scripts need Python \(PythonRuntime.oldestVersion.major).\(PythonRuntime.oldestVersion.minor) or later.")
            }
            chosenPath = url.path
        }
    }

    private func showProblem(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't Use That Python"
        alert.informativeText = message
        alert.runModal()
    }
}

// MARK: - Layout

private struct LayoutSettings: View {
    @State private var isCustom = Preferences.hasCustomLayout()
    @AppStorage(Preferences.interfaceMoves) private var showsMoves = true

    var body: some View {
        SettingsPane {
            SheetSection("Panels") {
                SheetRow("Arrangement", alignment: .center) {
                    Button("Reset Panel Layout") {
                        Preferences.resetLayout()
                        isCustom = false
                    }
                    .disabled(!isCustom)
                    .help("Put every panel back to its first size and place")
                }
                SheetNote("Puts every panel back to its first-launch size and place: the browser, inspector, effects and timeline, which are open, and the timeline's areas and layer heights. Projects are untouched. Also in the View menu.")
            }
            SheetSection("Movement") {
                SheetRow("Moves") {
                    Toggle("Show where things go", isOn: $showsMoves)
                }
                SheetNote("A short move shows what a change did to the window. Off, or with Reduce Motion on in System Settings, the change is there at once.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            isCustom = Preferences.hasCustomLayout()
        }
    }
}
