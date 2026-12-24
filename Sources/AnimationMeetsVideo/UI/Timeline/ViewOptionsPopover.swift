import SwiftUI

struct ViewOptionsPopover: View {
    /// 0 fits the whole timeline; 1 is the closest zoom.
    @Binding var zoomFraction: Double
    let onFit: () -> Void
    /// Which areas show, and each one's layer height.
    @Binding var areaLayout: TimelineAreaLayout
    /// Whether the view pages along with the playhead while playing.
    @Binding var followsPlayhead: Bool
    /// Layers with beats, as (layer ID, name), in timeline order.
    let beatLayers: [(id: UUID, name: String)]
    @Binding var beatLayerID: UUID?
    @Binding var clickOnBeats: Bool
    /// The click's pitch, in hertz.
    @Binding var clickFrequency: Double
    /// The click's volume, 0...1.
    @Binding var clickVolume: Double
    let onPreviewClick: () -> Void
    /// Whether the timeline can make any sound, which a pattern mostly can't.
    var hasSound = true
    /// The person's, as in the Timeline menu and the Settings window.
    @AppStorage(Preferences.timelineSkimming) private var skimming = true
    @AppStorage(Preferences.scrubAudio) private var scrubAudio = true
    @AppStorage(Preferences.hidesParameterRows) private var hidesParameterRows = false

    var body: some View {
        PopoverFrame {
            SheetSection("Zoom") {
                Slider(value: $zoomFraction, in: 0...1)
                    .accessibilityLabel("Zoom")
                    .accessibilityValue("\(Int((zoomFraction * 100).rounded())) percent")
                Button("Fit to Window", action: onFit)
                    .help("Fit the whole timeline in view (\\)")
                Toggle("Follow the playhead while playing", isOn: $followsPlayhead)
                    .help("When zoomed in, the view turns a page each time playback runs off its edge")
            }

            Groove()

            SheetSection("Skimming") {
                Toggle("Skimming", isOn: $skimming)
                    .help("While paused, show the frame under the pointer in the viewer as it moves over the timeline; the playhead stays put")
                // Set under Skimming, as in the browser, but never greyed
                // out: it is also the sound of moving the playhead.
                if hasSound {
                    Toggle("Scrub audio", isOn: $scrubAudio)
                        .help("Play a moment of the mix where the playhead is moved, or the pointer skims, while paused")
                        .padding(.leading, Design.Space.step)
                }
            }

            Groove()

            SheetSection("Areas") {
                Toggle("Parameter rows", isOn: Binding(get: { !hidesParameterRows }, set: { hidesParameterRows = !$0 }))
                    .toggleStyle(.checkbox)
                    .help("The rows under each layer for the parameters its clips have put in the timeline; hidden, they are kept for later")
                if !areaLayout.isOnePicture {
                    Toggle("Loop row", isOn: $areaLayout.showsLoop)
                        .toggleStyle(.checkbox)
                        .help("The bar under the ruler for drawing the stretch that playback repeats")
                    Toggle("Sections row", isOn: $areaLayout.showsSections)
                        .toggleStyle(.checkbox)
                }
                ForEach(areaLayout.present) { kind in
                    HStack(spacing: Design.Space.step) {
                        Toggle(kind.name, isOn: Binding(
                            get: { areaLayout.isShown(kind) },
                            set: { areaLayout.setShown(kind, $0) }
                        ))
                        .toggleStyle(.checkbox)
                        .frame(width: 72, alignment: .leading)
                        // Layer height: the same as pinching vertically
                        // over the area.
                        Slider(
                            value: Binding(
                                get: { areaLayout.layerHeight(kind) },
                                set: { areaLayout.setLayerHeight(kind, $0) }
                            ),
                            in: TimelineAreaLayout.layerHeightRange
                        )
                        .disabled(!areaLayout.isShown(kind))
                        .help("Layer height in the \(kind.name.lowercased()) area; pinch up and down over it to change it too")
                        .accessibilityLabel("\(kind.name) layer height")
                        .accessibilityValue("\(Int(areaLayout.layerHeight(kind).rounded())) points")
                    }
                }
            }

            Groove()

            SheetSection("Beat markers") {
                if beatLayers.isEmpty {
                    Text("No audio on this timeline has detected beats yet.")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("Show beats of", selection: $beatLayerID) {
                        Text("None").tag(UUID?.none)
                        ForEach(beatLayers, id: \.id) { layer in
                            Text(layer.name).tag(UUID?.some(layer.id))
                        }
                    }
                    Toggle("Tick on beats", isOn: $clickOnBeats)
                        .disabled(beatLayerID == nil)
                    if clickOnBeats {
                        ClickToneControls(frequency: $clickFrequency, volume: $clickVolume, onPreview: onPreviewClick)
                    }
                }
            }
        }
    }
}
