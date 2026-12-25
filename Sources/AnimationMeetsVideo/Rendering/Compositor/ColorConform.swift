import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import simd

/// The colors a source's frames are in: their primaries and transfer
/// function, as the decoder tags each frame (or the track's format
/// description says). The compositor converts every frame from these to
/// its timeline's color space before anything else is done to it, so a
/// clip from another space is drawn as it looks rather than with its
/// values read as the timeline's (code-review-notes.md, F153, F157).
struct SourceColors: Hashable, Sendable {
    enum Primaries: Hashable, Sendable {
        case rec709, rec2020, p3, smpteC, ebu3213
    }

    enum Transfer: Hashable, Sendable {
        /// Rec. 709's curve, which Rec. 601 and Rec. 2020 at SDR share.
        case rec709
        case pq, hlg, linear, sRGB
        case gamma(Double)
    }

    var primaries: Primaries
    var transfer: Transfer

    init(primaries: Primaries, transfer: Transfer) {
        self.primaries = primaries
        self.transfer = transfer
    }

    /// From the tags on a decoded frame; nil when a tag is missing or
    /// unknown, when the frame is drawn as it is.
    init?(buffer: CVBuffer) {
        func tag(_ key: CFString) -> String? { CVBufferCopyAttachment(buffer, key, nil) as? String }
        let gamma = (CVBufferCopyAttachment(buffer, kCVImageBufferGammaLevelKey, nil) as? NSNumber)?.doubleValue
        self.init(primaries: tag(kCVImageBufferColorPrimariesKey), transfer: tag(kCVImageBufferTransferFunctionKey), gamma: gamma)
    }

    /// From a track's format description; nil when it isn't tagged, when
    /// only the decoder knows what it will take the colors to be.
    init?(format: CMFormatDescription) {
        func tag(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
        let gamma = (CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_GammaLevel) as? NSNumber)?.doubleValue
        self.init(
            primaries: tag(kCMFormatDescriptionExtension_ColorPrimaries),
            transfer: tag(kCMFormatDescriptionExtension_TransferFunction), gamma: gamma
        )
    }

    private init?(primaries: String?, transfer: String?, gamma: Double?) {
        guard let primaries, let transfer else { return nil }
        switch primaries as CFString {
        case kCVImageBufferColorPrimaries_ITU_R_709_2: self.primaries = .rec709
        case kCVImageBufferColorPrimaries_ITU_R_2020: self.primaries = .rec2020
        case kCVImageBufferColorPrimaries_P3_D65, kCVImageBufferColorPrimaries_DCI_P3: self.primaries = .p3
        case kCVImageBufferColorPrimaries_SMPTE_C: self.primaries = .smpteC
        case kCVImageBufferColorPrimaries_EBU_3213: self.primaries = .ebu3213
        default: return nil
        }
        switch transfer as CFString {
        case kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferTransferFunction_ITU_R_2020,
             kCVImageBufferTransferFunction_SMPTE_240M_1995:
            self.transfer = .rec709
        case kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ: self.transfer = .pq
        case kCVImageBufferTransferFunction_ITU_R_2100_HLG: self.transfer = .hlg
        case kCVImageBufferTransferFunction_Linear: self.transfer = .linear
        case kCVImageBufferTransferFunction_sRGB: self.transfer = .sRGB
        case kCVImageBufferTransferFunction_UseGamma:
            guard let gamma, gamma > 0 else { return nil }
            self.transfer = .gamma(gamma)
        default: return nil
        }
    }

    /// The colors a timeline in `space` draws in.
    init(_ space: ProjectColorSpace) {
        switch space {
        case .rec709: self.init(primaries: .rec709, transfer: .rec709)
        case .rec2020PQ: self.init(primaries: .rec2020, transfer: .pq)
        case .rec2020HLG: self.init(primaries: .rec2020, transfer: .hlg)
        }
    }

    var isHDR: Bool { transfer == .pq || transfer == .hlg }
}

extension SourceColors.Primaries {
    /// The red, green and blue primaries and white point, as xy.
    private var chromaticities: (r: SIMD2<Double>, g: SIMD2<Double>, b: SIMD2<Double>, w: SIMD2<Double>) {
        let d65 = SIMD2(0.3127, 0.3290)
        switch self {
        case .rec709: return (SIMD2(0.640, 0.330), SIMD2(0.300, 0.600), SIMD2(0.150, 0.060), d65)
        case .rec2020: return (SIMD2(0.708, 0.292), SIMD2(0.170, 0.797), SIMD2(0.131, 0.046), d65)
        // DCI-P3's own white is taken as D65: it isn't adapted.
        case .p3: return (SIMD2(0.680, 0.320), SIMD2(0.265, 0.690), SIMD2(0.150, 0.060), d65)
        case .smpteC: return (SIMD2(0.630, 0.340), SIMD2(0.310, 0.595), SIMD2(0.155, 0.070), d65)
        case .ebu3213: return (SIMD2(0.640, 0.330), SIMD2(0.290, 0.600), SIMD2(0.150, 0.060), d65)
        }
    }

    /// Linear RGB in these primaries to CIE XYZ.
    var toXYZ: simd_double3x3 {
        let c = chromaticities
        func xyz(_ p: SIMD2<Double>) -> SIMD3<Double> { SIMD3(p.x / p.y, 1, (1 - p.x - p.y) / p.y) }
        let m = simd_double3x3(columns: (xyz(c.r), xyz(c.g), xyz(c.b)))
        let s = m.inverse * xyz(c.w)
        return simd_double3x3(columns: (m.columns.0 * s.x, m.columns.1 * s.y, m.columns.2 * s.z))
    }

    /// Linear RGB in these primaries to linear RGB in `other`'s.
    func matrix(to other: Self) -> simd_double3x3 {
        self == other ? matrix_identity_double3x3 : other.toXYZ.inverse * toXYZ
    }
}

/// Converts frames from their source's colors to a timeline's, on the GPU,
/// in the same terms as the Color kernel (`ColorKernels`): linear light
/// with 1.0 at reference white, so SDR white lands at 203 nits in a PQ
/// timeline and at 75% in an HLG one (BT.2408). HDR into an SDR timeline
/// keeps everything up to `toneMapKnee` of reference white as it is and
/// rolls what is brighter off toward white, by the largest channel so hues
/// hold, rather than clipping it.
enum ColorConform {
    /// Where an HDR source's roll-off starts in an SDR timeline, as a share
    /// of reference white; reference white itself lands at 0.95.
    static let toneMapKnee: Float = 0.9

    struct Parameters {
        var sourceTransfer: UInt32
        var targetTransfer: UInt32
        var gamma: Float
        var toneMap: UInt32
        var row0: SIMD4<Float>
        var row1: SIMD4<Float>
        /// The matrix's rows; the first's fourth lane is the knee.
        var row2: SIMD4<Float>
    }

    static func code(_ transfer: SourceColors.Transfer) -> (UInt32, Float) {
        switch transfer {
        case .rec709: (0, 1)
        case .pq: (1, 1)
        case .hlg: (2, 1)
        case .linear: (3, 1)
        case .sRGB: (4, 1)
        case .gamma(let gamma): (5, Float(gamma))
        }
    }

    /// The parameters taking `source` to `target`; nil when they are the
    /// same, and nothing is to be done.
    static func parameters(from source: SourceColors, to target: SourceColors) -> Parameters? {
        guard source != target else { return nil }
        let m = source.primaries.matrix(to: target.primaries)
        func row(_ i: Int) -> SIMD4<Float> { SIMD4(Float(m[0][i]), Float(m[1][i]), Float(m[2][i]), 0) }
        let (from, gamma) = code(source.transfer)
        let (to, _) = code(target.transfer)
        return Parameters(
            sourceTransfer: from, targetTransfer: to, gamma: gamma,
            toneMap: source.isHDR && !target.isHDR ? 1 : 0,
            row0: SIMD4(row(0).x, row(0).y, row(0).z, toneMapKnee), row1: row(1), row2: row(2)
        )
    }

    /// `image`, a frame in `source`'s colors, in `space`'s: itself when
    /// they are the same, or when the kernel can't run.
    static func conform(_ image: CIImage, from source: SourceColors?, to space: ProjectColorSpace) -> CIImage {
        guard let source, let parameters = parameters(from: source, to: SourceColors(space)) else { return image }
        let region = image.extent.integral
        guard !region.isEmpty, !region.isInfinite else { return image }
        let data = withUnsafeBytes(of: parameters) { Data($0) }
        return (try? ConformProcessor.apply(withExtent: region, inputs: [image], arguments: ["parameters": data])) ?? image
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    \(KernelPlace.source)

    struct Parameters {
        uint sourceTransfer;
        uint targetTransfer;
        float gamma;
        uint toneMap;
        float4 row0;
        float4 row1;
        float4 row2;
    };

    inline float dec709(float e) {
        float a = abs(e);
        return sign(e) * (a < 0.081 ? a / 4.5 : pow((a + 0.099) / 1.099, 1.0 / 0.45));
    }
    inline float enc709(float l) {
        float a = abs(l);
        return sign(l) * (a < 0.018 ? 4.5 * a : 1.099 * pow(a, 0.45) - 0.099);
    }
    inline float decSRGB(float e) {
        float a = abs(e);
        return sign(e) * (a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4));
    }
    inline float encSRGB(float l) {
        float a = abs(l);
        return sign(l) * (a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1.0 / 2.4) - 0.055);
    }

    constant float PQ_M1 = 0.1593017578125;
    constant float PQ_M2 = 78.84375;
    constant float PQ_C1 = 0.8359375;
    constant float PQ_C2 = 18.8515625;
    constant float PQ_C3 = 18.6875;
    inline float decPQ(float e) {
        float p = pow(clamp(abs(e), 0.0, 1.0), 1.0 / PQ_M2);
        float y = pow(max(p - PQ_C1, 0.0) / (PQ_C2 - PQ_C3 * p), 1.0 / PQ_M1);
        return sign(e) * y * 10000.0 / 203.0;
    }
    inline float encPQ(float l) {
        float p = pow(min(abs(l) * 203.0 / 10000.0, 1.0), PQ_M1);
        return sign(l) * pow((PQ_C1 + PQ_C2 * p) / (1.0 + PQ_C3 * p), PQ_M2);
    }

    constant float HLG_A = 0.17883277;
    constant float HLG_B = 0.28466892;
    constant float HLG_C = 0.55991073;
    constant float HLG_WHITE = 0.26500502;
    inline float decHLG(float e) {
        float a = abs(e);
        float s = a <= 0.5 ? a * a / 3.0 : (exp((a - HLG_C) / HLG_A) + HLG_B) / 12.0;
        return sign(e) * s / HLG_WHITE;
    }
    inline float encHLG(float l) {
        float s = abs(l) * HLG_WHITE;
        return sign(l) * (s <= 1.0 / 12.0 ? sqrt(3.0 * s) : HLG_A * log(12.0 * s - HLG_B) + HLG_C);
    }

    inline float decode(float e, uint transfer, float gamma) {
        switch (transfer) {
        case 1: return decPQ(e);
        case 2: return decHLG(e);
        case 3: return e;
        case 4: return decSRGB(e);
        case 5: return sign(e) * pow(abs(e), gamma);
        default: return dec709(e);
        }
    }
    inline float encode(float l, uint transfer, float gamma) {
        switch (transfer) {
        case 1: return encPQ(l);
        case 2: return encHLG(l);
        case 3: return l;
        case 4: return encSRGB(l);
        case 5: return sign(l) * pow(abs(l), 1.0 / gamma);
        default: return enc709(l);
        }
    }

    kernel void color_conform(texture2d<float, access::read> inTexture [[texture(0)]],
                              texture2d<float, access::write> outTexture [[texture(1)]],
                              constant Parameters &p [[buffer(0)]],
                              constant Place &place [[buffer(1)]],
                              uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) return;
        float4 pixel = readPlaced(inTexture, gid, place);
        float alpha = pixel.a;
        float3 c = alpha > 0.0 ? pixel.rgb / alpha : float3(0.0);
        c = float3(decode(c.r, p.sourceTransfer, p.gamma), decode(c.g, p.sourceTransfer, p.gamma), decode(c.b, p.sourceTransfer, p.gamma));
        c = float3(dot(p.row0.xyz, c), dot(p.row1.xyz, c), dot(p.row2.xyz, c));
        if (p.toneMap != 0) {
            // Past the knee, the largest channel rolls off toward 1 and
            // the others keep their share of it.
            float m = max(c.r, max(c.g, c.b));
            float k = p.row0.w;
            if (m > k) {
                float t = (m - k) / (1.0 - k);
                c *= (k + (1.0 - k) * t / (1.0 + t)) / m;
            }
        }
        c = float3(encode(c.r, p.targetTransfer, p.gamma), encode(c.g, p.targetTransfer, p.gamma), encode(c.b, p.targetTransfer, p.gamma));
        outTexture.write(float4(c * alpha, alpha), gid);
    }
    """

    private static let lock = NSLock()
    nonisolated(unsafe) private static var pipelines: [Int: MTLComputePipelineState] = [:]

    static func pipeline(on device: MTLDevice) -> MTLComputePipelineState? {
        lock.lock()
        defer { lock.unlock() }
        let key = ObjectIdentifier(device as AnyObject).hashValue
        if let cached = pipelines[key] { return cached }
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let function = library.makeFunction(name: "color_conform"),
              let state = try? device.makeComputePipelineState(function: function)
        else {
            NSLog("The color conversion kernel couldn't be compiled.")
            return nil
        }
        pipelines[key] = state
        return state
    }
}

final class ConformProcessor: CIImageProcessorKernel {
    override class var synchronizeInputs: Bool { false }
    override class var outputFormat: CIFormat { .RGBAh }

    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAh }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        outputRect
    }

    override class func process(
        with inputs: [any CIImageProcessorInput]?,
        arguments: [String: Any]?,
        output: any CIImageProcessorOutput
    ) throws {
        guard let input = inputs?.first,
              let commandBuffer = output.metalCommandBuffer,
              let source = input.metalTexture, let target = output.metalTexture,
              let data = arguments?["parameters"] as? Data, data.count == MemoryLayout<ColorConform.Parameters>.size,
              let pipeline = ColorConform.pipeline(on: commandBuffer.device),
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else {
            throw NSError(domain: "ConformProcessor", code: 1)
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(target, index: 1)
        data.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: data.count, index: 0) }
        var place = KernelPlace(of: input.region, in: output.region)
        encoder.setBytes(&place, length: MemoryLayout<KernelPlace>.size, index: 1)
        let width = pipeline.threadExecutionWidth
        let height = max(1, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreads(
            MTLSize(width: target.width, height: target.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1)
        )
        encoder.endEncoding()
    }
}
