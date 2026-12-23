import CoreMedia
import Foundation

/// What a layer's header says and offers about its mask, and the layers it
/// masks (docs/layer-masks.md).
struct LayerMaskSummary: Equatable {
    struct Choice: Equatable, Identifiable {
        var id: UUID
        var name: String
    }

    /// The layer's own mask, nil for none.
    var mask: LayerMask?
    /// The layer that masks it now; nil when it has no mask, or Layer Above
    /// has none to name.
    var maskName: String?
    var isMaskHidden = false
    /// What Layer Above would be; nil when it can't be chosen.
    var aboveName: String?
    /// The layers it can be masked by, by name, top first.
    var choices: [Choice] = []
    /// The names of the layers it masks, top first.
    var masked: [String] = []
    /// Also Show.
    var showsAsMask = false
    /// Its clips' effects that have nothing to read while it masks.
    var readsNothing = false
    var isAdjustment = false
    /// Whether its sound is heard, though it isn't seen.
    var isHeard = false
    /// Where its clips have no mask clip over them, in timeline time.
    var gaps: [CMTimeRange] = []

    init() {}

    init(of layer: TimelineLayer, in timeline: Timeline, project: EditingProject) {
        guard layer.kind == .video else { return }
        func name(_ layer: TimelineLayer) -> String { project.displayName(of: layer, in: timeline) }
        aboveName = timeline.maskAbove(layer.id).map(name)
        choices = timeline.maskOptions(for: layer.id).map { Choice(id: $0.id, name: name($0)) }
        if let own = layer.mask {
            let cutting = timeline.maskLayer(of: layer.id)
            mask = own
            maskName = cutting.map(name)
            isMaskHidden = cutting?.isHidden ?? false
            gaps = timeline.maskGaps(of: layer)
        }
        let cut = timeline.layersMasked(by: layer.id)
        guard !cut.isEmpty else { return }
        masked = cut.map(name)
        showsAsMask = layer.showsAsMask
        readsNothing = layer.blendsOrAdjusts
        isAdjustment = layer.isAdjustment
        isHeard = !layer.isHidden && layer.clips.contains { $0.enabled && project.playsAudio($0) }
    }

    /// What cuts the layer, in words; nil without a mask.
    var maskedByText: String? {
        guard let mask else { return nil }
        guard let maskName else { return "Masked by the layer above, but there is none, so it isn\u{2019}t cut" }
        let by = "Masked by \(maskName)\(mask.source == .above ? ", the layer above" : "") (\(mask.mode.name))"
        return isMaskHidden ? by + ". That layer is hidden, so it cuts nothing" : by
    }

    /// What the layer masks, in words, and what that does to it; nil when
    /// it masks none.
    var masksText: String? {
        guard !masked.isEmpty else { return nil }
        var parts = ["Masks \(masked.formatted(.list(type: .and)))"]
        parts.append(showsAsMask ? "It is drawn in its own place too" : "It isn\u{2019}t drawn itself")
        if isHeard, !showsAsMask { parts.append("Its sound still plays") }
        if readsNothing {
            parts.append(
                isAdjustment
                    ? "An adjustment has nothing below it to adjust in a mask"
                    : "Blending has nothing below it to read in a mask, so it does nothing to the mask"
            )
        }
        return parts.joined(separator: ". ")
    }

    /// What happens at `time` where the mask has no clip; nil elsewhere.
    func gapText(at time: CMTime) -> String? {
        guard let mask, let maskName, gaps.contains(where: { $0.containsTime(time) }) else { return nil }
        return mask.mode.isInverted
            ? "\(maskName) has no clip here, so this layer shows whole" : "\(maskName) has no clip here, so this layer is gone"
    }
}
