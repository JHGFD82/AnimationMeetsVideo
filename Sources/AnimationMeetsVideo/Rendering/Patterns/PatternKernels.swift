import CoreImage
import Foundation
import Metal
import os
import simd

/// The Metal side of drawing patterns (docs/pattern-designer.md, "Drawing
/// it"): putting a union fill's coverage and color together, sharing out
/// pictures among the instances, and a period's average. Every sum is
/// finished in 32-bit float before it is written.
enum PatternKernels {
    struct Fill {
        var start: SIMD2<Int32>
        var width: UInt32
        /// 0: `color` everywhere. 1: from the color picture, by its own
        /// alpha. 2: by the separate coverage, its alpha being the paint's.
        var kind: UInt32
        var color: SIMD4<Float>
        var opacity: Float
    }

    struct Instance {
        /// From the raster to the pattern's pixels, about `origin`.
        var inverse: SIMD4<Float>
        var origin: SIMD2<Float>
        var coloring: UInt32
        var opacity: Float
        /// Which of the art's smaller sizes it is read from.
        var level: Float
        var unused = SIMD3<Float>.zero
    }

    /// A ripple, for the pattern too small to see.
    struct Ripple {
        var red: SIMD4<Float>
        var green: SIMD4<Float>
        var blue: SIMD4<Float>
        var from: SIMD2<Float>
        var way: SIMD2<Float>
        var perLength: Float
        var width: Float
        var phase: Float
        var amount: Float
        var opacity: Float
        var source: UInt32
        var scale: Float
        var unused: UInt32 = 0
    }

    struct Waves {
        /// From the picture's pixels, rows from the top, to where the
        /// ripples are measured.
        var toPlace: SIMD4<Float>
        var toPlaceOffset: SIMD2<Float>
        var start: SIMD2<Int32>
        var count: UInt32
    }

    struct Picture {
        /// From the pattern's pixels to the picture's, rows from the top.
        var toArt: SIMD4<Float>
        var toArtOffset: SIMD2<Float>
        var artSize: SIMD2<Float>
        var start: SIMD2<Int32>
        var columns: UInt32
        var block: UInt32
        var cellSides: UInt32
        /// 2: cut to cells that may lie over each other.
        var isCut: UInt32
        /// The largest of the instances'.
        var level: Float
        var opacity: Float
        var colorings: UInt32
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Fill { int2 start; uint width; uint kind; float4 color; float opacity; };

    kernel void patternFill(
        device const float *covered [[buffer(0)]], device const half4 *color [[buffer(1)]],
        device const float *share [[buffer(2)]], constant Fill &fill [[buffer(3)]],
        texture2d<float, access::write> target [[texture(0)]], uint2 at [[thread_position_in_grid]]
    ) {
        uint2 pixel = uint2(int2(at) + fill.start);
        uint index = pixel.y * fill.width + pixel.x;
        float alpha = covered[index];
        float4 result = float4(0.0);
        if (alpha > 0.0) {
            if (fill.kind == 0) {
                result = float4(fill.color.rgb * alpha, alpha);
            } else {
                float4 filled = float4(color[index]);
                if (fill.kind == 1) {
                    // Opaque paints: the color alone is taken.
                    if (filled.a > 0.0) { result = float4(filled.rgb / filled.a * alpha, alpha); }
                } else if (share[index] > 0.0) {
                    result = min(filled / share[index], 1.0) * alpha;
                }
            }
        }
        target.write(result * fill.opacity, at);
    }

    struct Instance { float4 inverse; float2 origin; uint coloring; float opacity; float level; float3 unused; };
    struct Picture {
        float4 toArt; float2 toArtOffset; float2 artSize; int2 start;
        uint columns; uint block; uint cellSides; uint isCut; float level; float opacity; uint colorings;
    };
    // A side: its outward direction, how far out it is, and whether what is
    // inside is carried on past it.
    constexpr sampler artSampler(filter::linear, mip_filter::linear, address::clamp_to_edge, coord::normalized);

    static inline float2 local(constant Instance &instance, float2 point) {
        float2 from = point - instance.origin;
        return float2(dot(instance.inverse.xy, from), dot(instance.inverse.zw, from));
    }
    static inline float inside(float2 point, constant float4 *sides, uint count) {
        float depth = INFINITY;
        for (uint side = 0; side < count; side++) { depth = min(depth, sides[side].z - dot(sides[side].xy, point)); }
        return depth;
    }
    // How many pixels of the raster a step of 1 toward a side is.
    static inline float pixels(constant Instance &instance, float2 direction) {
        float2 slope = float2(dot(instance.inverse.xz, direction), dot(instance.inverse.yw, direction));
        return 1.0 / max(length(slope), 1e-12);
    }
    static inline float4 sampled(texture2d<float> art, constant Picture &picture, constant Instance &instance, float2 point) {
        float2 place = float2(dot(picture.toArt.xy, point), dot(picture.toArt.zw, point)) + picture.toArtOffset;
        return art.sample(artSampler, place / picture.artSize, level(instance.level));
    }
    // The color as the instance's coloring and opacity have it.
    static inline float4 colored(float4 color, constant Instance &instance, constant Picture &picture, device const float3x3 *colorings) {
        if (picture.colorings > 1 && instance.coloring > 0) { color.rgb = max(colorings[instance.coloring] * color.rgb, 0.0); }
        return color * instance.opacity;
    }
    // How much of a pixel the picture's own edges leave.
    static inline float coverage(constant Instance &instance, float2 point, constant float4 *sides, bool isCut) {
        float share = 1.0;
        for (uint side = 0; side < 4; side++) {
            bool carried = sides[side].w > 0.0;
            if (carried && isCut) { continue; }
            float depth = (sides[side].z - dot(sides[side].xy, point)) * pixels(instance, sides[side].xy);
            share *= saturate(depth + (carried ? 1.5 : 0.5));
        }
        return share;
    }

    // The pixel shared out by the cells.
    static inline float4 shared(
        constant Instance *instances, device const uint *list, uint from, uint to, constant float4 *cell, constant float4 *edges,
        constant Picture &picture, device const float3x3 *colorings, texture2d<float> art, uint2 pixel
    ) {
        float4 result = float4(0.0);
        float2 middle = float2(pixel) + 0.5;
        // Each point is the instance's whose cell it is deepest in: one
        // and no more.
        float deepest = -INFINITY; uint owner = list[from]; float2 place = float2(0.0);
        for (uint index = from; index < to; index++) {
            float2 point = local(instances[list[index]], middle);
            float depth = inside(point, cell, picture.cellSides);
            if (depth > deepest) { deepest = depth; owner = list[index]; place = point; }
        }
        float room = INFINITY;
        for (uint side = 0; side < picture.cellSides; side++) {
            room = min(room, (cell[side].z - dot(cell[side].xy, place)) * pixels(instances[owner], cell[side].xy));
        }
        if (room > 0.7072) {
            result = colored(sampled(art, picture, instances[owner], place), instances[owner], picture, colorings) * coverage(instances[owner], place, edges, true);
            return result;
        }
        for (uint y = 0; y < 8; y++) {
            for (uint x = 0; x < 8; x++) {
                float2 spot = float2(pixel) + (float2(x, y) + 0.5) / 8.0;
                float best = -INFINITY; float2 its = float2(0.0); uint whose = owner;
                for (uint index = from; index < to; index++) {
                    float2 point = local(instances[list[index]], spot);
                    float depth = inside(point, cell, picture.cellSides);
                    if (depth > best) { best = depth; its = point; whose = list[index]; }
                }
                bool shows = true;
                for (uint side = 0; side < 4; side++) {
                    shows = shows && (edges[side].w > 0.0 || dot(edges[side].xy, its) <= edges[side].z);
                }
                if (shows) { result += colored(sampled(art, picture, instances[whose], its), instances[whose], picture, colorings); }
            }
        }
        return result / 64.0;
    }

    // How deep in the cell a point is, in pixels of the raster.
    static inline float room(constant Instance &instance, float2 point, constant float4 *cell, uint count) {
        float room = INFINITY;
        for (uint side = 0; side < count; side++) { room = min(room, (cell[side].z - dot(cell[side].xy, point)) * pixels(instance, cell[side].xy)); }
        return room;
    }

    // The pixel where cells may lie over each other, or part: each point of
    // it is the last drawn's whose cell has it, or nobody's. Only an
    // instance that has faded shows what is under it.
    static inline float4 layered(
        constant Instance *instances, device const uint *list, uint from, uint to, constant float4 *cell, constant float4 *edges,
        constant Picture &picture, device const float3x3 *colorings, texture2d<float> art, uint2 pixel
    ) {
        float4 result = float4(0.0);
        float2 middle = float2(pixel) + 0.5;
        bool isShared = false;
        for (uint index = to; index > from && result.a < 1.0; index--) {
            constant Instance &instance = instances[list[index - 1]];
            float2 point = local(instance, middle);
            float depth = room(instance, point, cell, picture.cellSides);
            if (depth < -0.7072) { continue; }
            if (depth <= 0.7072) { isShared = true; break; }
            result += (1.0 - result.a) * (colored(sampled(art, picture, instance, point), instance, picture, colorings) * coverage(instance, point, edges, true));
        }
        if (!isShared) { return result; }
        result = float4(0.0);
        for (uint y = 0; y < 8; y++) {
            for (uint x = 0; x < 8; x++) {
                float2 spot = float2(pixel) + (float2(x, y) + 0.5) / 8.0;
                float4 color = float4(0.0);
                for (uint index = to; index > from && color.a < 1.0; index--) {
                    constant Instance &instance = instances[list[index - 1]];
                    float2 point = local(instance, spot);
                    // On an edge within rounding is in, or a point between two
                    // cells at rest could be in neither.
                    if (room(instance, point, cell, picture.cellSides) < -0.002) { continue; }
                    bool shows = true;
                    for (uint side = 0; side < 4; side++) {
                        shows = shows && (edges[side].w > 0.0 || dot(edges[side].xy, point) <= edges[side].z);
                    }
                    if (shows) { color += (1.0 - color.a) * colored(sampled(art, picture, instance, point), instance, picture, colorings); }
                }
                result += color;
            }
        }
        return result / 64.0;
    }

    kernel void patternPicture(
        constant Instance *instances [[buffer(0)]], device const uint *starts [[buffer(1)]], device const uint *list [[buffer(2)]],
        constant float4 *cell [[buffer(3)]], constant float4 *edges [[buffer(4)]], constant Picture &picture [[buffer(5)]],
        device const float3x3 *colorings [[buffer(6)]],
        texture2d<float> art [[texture(0)]], texture2d<float, access::write> target [[texture(1)]], uint2 at [[thread_position_in_grid]]
    ) {
        uint2 pixel = uint2(int2(at) + picture.start);
        uint block = pixel.y / picture.block * picture.columns + pixel.x / picture.block;
        uint from = starts[block], to = starts[block + 1];
        float4 result = float4(0.0);
        if (from == to) { target.write(result, at); return; }
        float2 middle = float2(pixel) + 0.5;

        if (picture.isCut == 0) {
            // The last drawn is on top, so from it down until nothing shows.
            for (uint index = to; index > from && result.a < 1.0; index--) {
                constant Instance &instance = instances[list[index - 1]];
                float2 point = local(instance, middle);
                float share = coverage(instance, point, edges, false);
                if (share <= 0.0) { continue; }
                result += (1.0 - result.a) * (colored(sampled(art, picture, instance, point), instance, picture, colorings) * share);
            }
            target.write(result * picture.opacity, at);
            return;
        }

        float4 color = picture.isCut == 2
            ? layered(instances, list, from, to, cell, edges, picture, colorings, art, pixel)
            : shared(instances, list, from, to, cell, edges, picture, colorings, art, pixel);
        target.write(color * picture.opacity, at);
    }

    // A pixel is the last instance's that has art there; what is left of it
    // goes by the cells.
    kernel void patternOwned(
        constant Instance *instances [[buffer(0)]], device const uint *starts [[buffer(1)]], device const uint *list [[buffer(2)]],
        constant float4 *cell [[buffer(3)]], constant float4 *edges [[buffer(4)]], constant Picture &picture [[buffer(5)]],
        device const float3x3 *colorings [[buffer(6)]],
        texture2d<float> art [[texture(0)]], texture2d<float, access::write> target [[texture(1)]], texture2d<float> own [[texture(2)]],
        uint2 at [[thread_position_in_grid]]
    ) {
        uint2 pixel = uint2(int2(at) + picture.start);
        uint block = pixel.y / picture.block * picture.columns + pixel.x / picture.block;
        uint from = starts[block], to = starts[block + 1];
        float4 result = float4(0.0);
        if (from == to) { target.write(result, at); return; }
        float left = 1.0;
        float2 middle = float2(pixel) + 0.5;
        for (uint index = to; index > from && left > 0.0; index--) {
            constant Instance &instance = instances[list[index - 1]];
            float2 point = local(instance, middle);
            float share = coverage(instance, point, edges, false);
            if (share <= 0.0) { continue; }
            share = min(share * sampled(own, picture, instance, point).a, 1.0) * left;
            result += colored(sampled(art, picture, instance, point), instance, picture, colorings) * share;
            left -= share;
        }
        if (left > 0.0) {
            float4 color = picture.isCut == 2
                ? layered(instances, list, from, to, cell, edges, picture, colorings, art, pixel)
                : shared(instances, list, from, to, cell, edges, picture, colorings, art, pixel);
            result += color * left;
        }
        target.write(result * picture.opacity, at);
    }

    kernel void patternAverage(
        texture2d<float> picture [[texture(0)]], texture2d<float, access::write> target [[texture(1)]], uint2 at [[thread_position_in_grid]]
    ) {
        float4 sum = float4(0.0);
        uint2 size = uint2(picture.get_width(), picture.get_height());
        for (uint y = 0; y < size.y; y++) {
            for (uint x = 0; x < size.x; x++) { sum += picture.read(uint2(x, y)); }
        }
        target.write(sum / float(size.x * size.y), at);
    }

    struct Ripple {
        float4 red; float4 green; float4 blue; float2 from; float2 way;
        float perLength; float width; float phase; float amount; float opacity; uint source; float scale; uint unused;
    };
    struct Waves { float4 toPlace; float2 toPlaceOffset; int2 start; uint count; };

    // What `PatternRipple` makes of an instance, made of the average by where
    // each pixel is.
    kernel void patternRippled(
        texture2d<float> flat [[texture(0)]], texture2d<float, access::write> target [[texture(1)]],
        constant Ripple *ripples [[buffer(0)]], constant Waves &waves [[buffer(1)]], uint2 at [[thread_position_in_grid]]
    ) {
        float2 pixel = float2(int2(at) + waves.start) + 0.5;
        float2 place = float2(dot(waves.toPlace.xy, pixel), dot(waves.toPlace.zw, pixel)) + waves.toPlaceOffset;
        float4 color = flat.read(at);
        float scale = 1.0;
        for (uint index = 0; index < waves.count; index++) {
            constant Ripple &ripple = ripples[index];
            // Instances at moments of their own are at every one.
            float strength = 0.5 * ripple.width;
            if (ripple.source < 2) {
                float along = ripple.source == 0 ? length(place - ripple.from) : dot(place, ripple.way);
                float into = fract(along * ripple.perLength - ripple.phase);
                strength = into < ripple.width ? 0.5 - 0.5 * cos(2.0 * M_PI_F * into / ripple.width) : 0.0;
            }
            strength *= ripple.amount;
            float3 changed = float3(dot(ripple.red.xyz, color.rgb), dot(ripple.green.xyz, color.rgb), dot(ripple.blue.xyz, color.rgb));
            color.rgb = max(mix(color.rgb, changed, strength), 0.0);
            color *= mix(1.0, ripple.opacity, strength);
            scale *= mix(1.0, ripple.scale, strength);
        }
        // Smaller instances leave that much less covered.
        color *= min(scale * scale, 1.0);
        target.write(color, at);
    }

    kernel void patternFade(
        texture2d<float> picture [[texture(0)]], texture2d<float> flat [[texture(1)]], texture2d<float, access::write> target [[texture(2)]],
        constant float &share [[buffer(0)]], uint2 at [[thread_position_in_grid]]
    ) {
        float4 from = picture.read(at);
        target.write(from + (flat.read(at) - from) * share, at);
    }
    """

    private struct Compiled {
        var library: MTLLibrary?
        var pipelines: [String: MTLComputePipelineState] = [:]
    }

    private static let compiled = OSAllocatedUnfairLock(uncheckedState: [ObjectIdentifier: Compiled]())

    static func pipeline(_ name: String, on device: MTLDevice) -> MTLComputePipelineState? {
        compiled.withLockUnchecked { all in
            let key = ObjectIdentifier(device as AnyObject)
            if let made = all[key]?.pipelines[name] { return made }
            if all[key] == nil {
                do {
                    all[key] = Compiled(library: try device.makeLibrary(source: source, options: nil))
                } catch {
                    NSLog("The pattern kernels couldn't be compiled: %@", "\(error)")
                    all[key] = Compiled()
                }
            }
            guard let function = all[key]?.library?.makeFunction(name: name), let state = try? device.makeComputePipelineState(function: function)
            else { return nil }
            all[key]?.pipelines[name] = state
            return state
        }
    }
}

/// Work of the pattern's kernels, as a step of a Core Image graph.
class PatternStage: CIImageProcessorKernel {
    /// What a stage needs besides its inputs, for one picture.
    class Work: NSObject {
        let kernel: String
        /// How many pictures it reads.
        let inputs: Int32

        init(kernel: String, inputs: Int32) {
            self.kernel = kernel
            self.inputs = inputs
        }

        /// The part of input `index` read for `output`.
        func read(_ index: Int, for output: CGRect) -> CGRect { output }

        func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {}

        /// The pictures to read as `art`, made before the kernel is encoded.
        func art(_ inputs: [any CIImageProcessorInput], _ buffer: MTLCommandBuffer) -> [MTLTexture] { [] }
    }

    private struct Failed: Error {}

    override class var synchronizeInputs: Bool { false }
    override class var outputFormat: CIFormat { .RGBAh }
    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAh }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        guard let work = arguments?["work"] as? Work, input < work.inputs else { return markRect }
        return work.read(Int(input), for: outputRect)
    }

    private static let markRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let marks = OSAllocatedUnfairLock(initialState: 0)

    /// A last input, a pixel of a color no other stage has. Core Image took
    /// two stages with the same inputs, or none, for one and the same
    /// however their arguments differed, and drew the first in both places.
    private static func mark() -> CIImage {
        let number = marks.withLock { number in
            number = (number + 1) % (1 << 30)
            return number
        }
        func part(_ shift: Int) -> CGFloat { CGFloat((number >> shift) & 1023) / 1023 }
        return CIImage(color: CIColor(red: part(0), green: part(10), blue: part(20))).cropped(to: markRect)
    }

    override class func process(
        with inputs: [any CIImageProcessorInput]?, arguments: [String: Any]?, output: any CIImageProcessorOutput
    ) throws {
        guard let work = arguments?["work"] as? Work, let buffer = output.metalCommandBuffer, let target = output.metalTexture,
              let pipeline = PatternKernels.pipeline(work.kernel, on: buffer.device)
        else { throw Failed() }
        let art = work.art(inputs ?? [], buffer)
        guard let encoder = buffer.makeComputeCommandEncoder() else { throw Failed() }
        encoder.setComputePipelineState(pipeline)
        work.encode(encoder, inputs: inputs ?? [], art: art, output: output)
        let width = pipeline.threadExecutionWidth
        encoder.dispatchThreads(
            MTLSize(width: target.width, height: target.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: max(1, pipeline.maxTotalThreadsPerThreadgroup / width), depth: 1)
        )
        encoder.endEncoding()
        // Its buffers are used again only once the GPU is done with them.
        buffer.addCompletedHandler { [work = Held(work)] _ in withExtendedLifetime(work) {} }
    }

    private struct Held: @unchecked Sendable {
        let work: Work
        init(_ work: Work) { self.work = work }
    }

    static func image(_ work: Work, over rect: CGRect, from inputs: [CIImage] = []) -> CIImage? {
try? apply(withExtent: rect, inputs: inputs + [mark()], arguments: ["work": work])
    }
}

/// The average of a small picture, as one pixel, and another faded into it.
enum PatternAverage {
    private final class Average: PatternStage.Work {
        let rect: CGRect

        init(of rect: CGRect) {
            self.rect = rect
            super.init(kernel: "patternAverage", inputs: 1)
        }

        override func read(_ index: Int, for output: CGRect) -> CGRect { rect }

        override func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {
            encoder.setTexture(inputs.first?.metalTexture, index: 0)
            encoder.setTexture(output.metalTexture, index: 1)
        }
    }

    private final class Fade: PatternStage.Work {
        var share: Float

        init(_ share: Double) {
            self.share = Float(share)
            super.init(kernel: "patternFade", inputs: 2)
        }

        override func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {
            for (index, input) in inputs.prefix(2).enumerated() { encoder.setTexture(input.metalTexture, index: index) }
            encoder.setTexture(output.metalTexture, index: 2)
            encoder.setBytes(&share, length: MemoryLayout<Float>.size, index: 0)
        }
    }

    /// `picture`'s average over `rect`, everywhere in `region`: of its
    /// premultiplied colors, their alpha too.
    static func flat(_ picture: CIImage, over rect: CGRect, in region: CGRect) -> CIImage? {
        let padded = picture.composited(over: CIImage(color: .clear).cropped(to: rect)).cropped(to: rect)
        return PatternStage.image(Average(of: rect), over: CGRect(x: 0, y: 0, width: 1, height: 1), from: [padded])?
            .clampedToExtent().cropped(to: region)
    }

    private final class Rippled: PatternStage.Work {
        let ripples: [PatternKernels.Ripple]
        var waves: PatternKernels.Waves
        let raster: PatternRaster

        init(_ ripples: [PatternKernels.Ripple], _ waves: PatternKernels.Waves, on raster: PatternRaster) {
            self.ripples = ripples
            self.waves = waves
            self.raster = raster
            super.init(kernel: "patternRippled", inputs: 1)
        }

        override func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {
            var waves = waves
            waves.start = raster.start(of: output.region)
            encoder.setTexture(inputs.first?.metalTexture, index: 0)
            encoder.setTexture(output.metalTexture, index: 1)
            encoder.setBuffer(
                encoder.device.makeBuffer(bytes: ripples, length: ripples.count * MemoryLayout<PatternKernels.Ripple>.stride, options: .storageModeShared),
                offset: 0, index: 0
            )
            encoder.setBytes(&waves, length: MemoryLayout<PatternKernels.Waves>.stride, index: 1)
        }
    }

    /// A pattern's average with its ripples' colors, Opacity and Scale, as strong at
    /// each pixel as they are on an instance there: cells too small to see
    /// have waves that aren't. `toPlace` is from the picture to where ripples
    /// are measured.
    static func rippled(_ flat: CIImage, by ripples: [PatternRipple], over region: CGRect, toPlace: CGAffineTransform) -> CIImage? {
        let shown = ripples.filter { $0.change.color != .none || $0.change.opacity != 1 || $0.change.scale < 1 }
        guard !shown.isEmpty else { return flat }
        let raster = PatternRaster(rect: region), matrix = raster.fromImage.inverted().concatenating(toPlace)
        let kernels = shown.map { ripple in
            let color = ripple.change.color.sampled.transpose, angle = ripple.angle * .pi / 180
            return PatternKernels.Ripple(
                red: SIMD4(color.columns.0, 0), green: SIMD4(color.columns.1, 0), blue: SIMD4(color.columns.2, 0),
                from: SIMD2(Float(ripple.point.x), Float(ripple.point.y)), way: SIMD2(Float(cos(angle)), Float(sin(angle))),
                perLength: Float(1 / ripple.length), width: Float(ripple.width), phase: Float(ripple.phase), amount: Float(ripple.amount),
                opacity: Float(ripple.change.opacity), source: ripple.source == .point ? 0 : ripple.source == .direction ? 1 : 2,
                scale: Float(ripple.change.scale)
            )
        }
        let waves = PatternKernels.Waves(
            toPlace: SIMD4(Float(matrix.a), Float(matrix.c), Float(matrix.b), Float(matrix.d)),
            toPlaceOffset: SIMD2(Float(matrix.tx), Float(matrix.ty)), start: .zero, count: UInt32(kernels.count)
        )
        return PatternStage.image(Rippled(kernels, waves, on: raster), over: region, from: [flat])
    }

    static func fade(_ picture: CIImage, into flat: CIImage, by share: Double, over region: CGRect) -> CIImage? {
        let padded = picture.composited(over: CIImage(color: .clear).cropped(to: region)).cropped(to: region)
        return PatternStage.image(Fade(share), over: region, from: [padded, flat])
    }
}
