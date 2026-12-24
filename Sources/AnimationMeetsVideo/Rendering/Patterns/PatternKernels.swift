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
        var unused: UInt32 = 0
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
        var isCut: UInt32
        var level: Float
        var opacity: Float
        var colorings: UInt32
        /// The one coloring drawn, counted from 1; 0 for all of them.
        var only: UInt32 = 0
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

    struct Instance { float4 inverse; float2 origin; uint coloring; uint unused; };
    struct Picture {
        float4 toArt; float2 toArtOffset; float2 artSize; int2 start;
        uint columns; uint block; uint cellSides; uint isCut; float level; float opacity; uint colorings; uint only;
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
    static inline float4 sampled(texture2d<float> art, constant Picture &picture, float2 point) {
        float2 place = float2(dot(picture.toArt.xy, point), dot(picture.toArt.zw, point)) + picture.toArtOffset;
        return art.sample(artSampler, place / picture.artSize, level(picture.level));
    }
    // The color as the instance's coloring has it.
    static inline float4 colored(float4 color, constant Instance &instance, constant Picture &picture, constant float3x3 *colorings) {
        if (picture.only > 0 && instance.coloring + 1 != picture.only) { return float4(0.0); }
        if (picture.colorings < 2 || instance.coloring == 0) { return color; }
        return float4(max(colorings[instance.coloring] * color.rgb, 0.0), color.a);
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
        constant Picture &picture, constant float3x3 *colorings, texture2d<float> art, uint2 pixel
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
            result = colored(sampled(art, picture, place), instances[owner], picture, colorings) * coverage(instances[owner], place, edges, true);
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
                if (shows) { result += colored(sampled(art, picture, its), instances[whose], picture, colorings); }
            }
        }
        return result / 64.0;
    }

    kernel void patternPicture(
        constant Instance *instances [[buffer(0)]], device const uint *starts [[buffer(1)]], device const uint *list [[buffer(2)]],
        constant float4 *cell [[buffer(3)]], constant float4 *edges [[buffer(4)]], constant Picture &picture [[buffer(5)]],
        constant float3x3 *colorings [[buffer(6)]],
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
                result += (1.0 - result.a) * (colored(sampled(art, picture, point), instance, picture, colorings) * share);
            }
            target.write(result * picture.opacity, at);
            return;
        }

        target.write(shared(instances, list, from, to, cell, edges, picture, colorings, art, pixel) * picture.opacity, at);
    }

    // A pixel is the last instance's that has art there; what is left of it
    // goes by the cells.
    kernel void patternOwned(
        constant Instance *instances [[buffer(0)]], device const uint *starts [[buffer(1)]], device const uint *list [[buffer(2)]],
        constant float4 *cell [[buffer(3)]], constant float4 *edges [[buffer(4)]], constant Picture &picture [[buffer(5)]],
        constant float3x3 *colorings [[buffer(6)]],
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
            share = min(share * sampled(own, picture, point).a, 1.0) * left;
            result += colored(sampled(art, picture, point), instance, picture, colorings) * share;
            left -= share;
        }
        if (left > 0.0) { result += shared(instances, list, from, to, cell, edges, picture, colorings, art, pixel) * left; }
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

    static func fade(_ picture: CIImage, into flat: CIImage, by share: Double, over region: CGRect) -> CIImage? {
        let padded = picture.composited(over: CIImage(color: .clear).cropped(to: region)).cropped(to: region)
        return PatternStage.image(Fade(share), over: region, from: [padded, flat])
    }
}
