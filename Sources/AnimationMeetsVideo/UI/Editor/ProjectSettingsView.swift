import SwiftUI

/// The project's own settings (File > Project Settings…). Changes apply
/// together on Done, as one undoable edit.
struct ProjectSettingsView: View {
    /// What the sheet changes.
    struct Settings: Equatable {
        var name: String
        var copiesMediaOnImport: Bool
        var jointAudioCrossfade: AudioCrossfade
        var beatFraming: BeatFraming
    }

    let project: EditingProject
    /// The package, whose ProRes copies the sheet says the size of; nil
    /// for a project not saved yet.
    var packageURL: URL?
    let onApply: (Settings) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var copiesMediaOnImport = true
    @State private var jointAudioCrossfade = AudioCrossfade.sCurve
    @State private var beatThreshold = BeatFraming.defaultThreshold
    /// What the ProRes copies take on disk, read as the sheet opens.
    @State private var copiesBytes: Int64 = 0

    private static let importNote = "The import dialog starts with this choice and can still change it for one import. Off, imported files stay where they are and the project refers to them in place."
    private static let copiesNote = "Every clip placed in a timeline is copied to ProRes in the background, the whole clip (its scene of the file), unless it is ProRes already. The viewer, renders and export all draw from the copies, which decode faster than H.264 or HEVC. Copying pauses while playing, an export finishes any still missing first, and a copy is deleted when no clip uses it or its file is replaced."
    private static let crossfadeNote = "How the sound of two clips crossfades under a transition joining them, while it is attached to their pictures. A transition can choose its own; detached sound takes the Audio transitions."

    private static let beatNote = "A beat between two frames goes on the frame before it (left) while it is within this much of that frame, and on the frame after it (right) past that. Every timeline follows it: the triangles in the ruler, clips snapping to beats, the motion designer, and keyframes made from beats. Sound still lands on the beat itself."

    private var beatPercent: String { "\(Int((beatThreshold * 100).rounded()))%" }

    var body: some View {
        SheetFrame(
            title: "Project Settings",
            subtitle: "These apply to the whole project. Changes are made together when you save them, and can be undone.",
            width: Design.SheetWidth.standard,
            scrollsContent: true
        ) {
            SheetSection {
                SheetRow("Name") {
                    TextField("Name", text: $name)
                        .labelsHidden()
                }
            }

            SheetSection("Importing") {
                SheetRow("Media files", alignment: .center) {
                    Toggle("Copy into the project", isOn: $copiesMediaOnImport)
                        .accessibilityHint(Self.importNote)
                }
                SheetNote(Self.importNote)
            }

            SheetSection("ProRes copies (proxies)") {
                SheetNote(Self.copiesNote)
                if packageURL != nil {
                    SheetRow("On disk", alignment: .center) {
                        Text(copiesBytes == 0 ? "None" : ByteCountFormatter.string(fromByteCount: copiesBytes, countStyle: .file))
                            .foregroundStyle(Design.textSecondary)
                    }
                }
            }

            SheetSection("Beats") {
                SheetRow("Frame before", alignment: .center) {
                    HStack(spacing: Design.Space.group) {
                        Slider(value: $beatThreshold, in: 0...1, step: 0.05)
                            .labelsHidden()
                            .accessibilityLabel("Beats go on the frame before")
                            .accessibilityValue("within \(beatPercent) of the frame")
                            .accessibilityHint(Self.beatNote)
                        Text(beatPercent)
                            .monospacedDigit()
                            .foregroundStyle(Design.textSecondary)
                            .frame(width: 44, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                }
                SheetNote(Self.beatNote)
            }

            SheetSection("Transitions") {
                SheetRow("Sound at cuts", alignment: .center) {
                    Picker("Sound at cuts", selection: $jointAudioCrossfade) {
                        ForEach(AudioCrossfade.allCases) { shape in
                            Text(shape.name).tag(shape)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help(jointAudioCrossfade.detail)
                    .accessibilityHint(Self.crossfadeNote)
                }
                SheetNote(Self.crossfadeNote)
            }
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Save Settings") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                onApply(Settings(
                    name: trimmed.isEmpty ? project.name : trimmed,
                    copiesMediaOnImport: copiesMediaOnImport,
                    jointAudioCrossfade: jointAudioCrossfade,
                    beatFraming: BeatFraming(threshold: beatThreshold)
                ))
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .onAppear {
            name = project.name
            copiesMediaOnImport = project.copiesMediaOnImport
            jointAudioCrossfade = project.jointAudioCrossfade
            beatThreshold = project.beatFraming.threshold
            if let packageURL { copiesBytes = ViewerCopies.bytes(in: packageURL) }
        }
    }
}

/// The project settings for a sheet, reading the project only once shown,
/// so the scene that presents it doesn't depend on the project.
struct ProjectSettingsSheet: View {
    @Binding var project: EditingProject
    var packageURL: URL?

    var body: some View {
        ProjectSettingsView(project: project, packageURL: packageURL) { settings in
            var changed = project
            changed.name = settings.name
            changed.copiesMediaOnImport = settings.copiesMediaOnImport
            changed.jointAudioCrossfade = settings.jointAudioCrossfade
            changed.beatFraming = settings.beatFraming
            if changed != project { project = changed }
        }
    }
}
