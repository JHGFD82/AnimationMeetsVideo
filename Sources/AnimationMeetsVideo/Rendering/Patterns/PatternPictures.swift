import CoreGraphics
import CoreImage
import Foundation
import Metal
import simd

/// A picture of a pattern's art, footage say, and where it is.
struct PatternPicture {
    var image: CIImage
    /// From the picture's pixels, rows from the top, to the pattern's,
    /// measured from the Center.
    var place: CGAffineTransform
    var opacity = 1.0
    /// The grades of its finished picture, in order.
    var grades: [[ColorOp]] = []
    /// Whether its sides that lie on the cell's go on past them. Not for
    /// one drawn to be repeated, which has done so itself.
    var carries = true

    var size: CGSize { image.extent.size }
    /// Its corners in the pattern's pixels, going round.
    var corners: [CGPoint] {
        [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
            .map { $0.applying(place) }
    }
    var box: CGRect { CGRect(origin: .zero, size: size).applying(place) }

    /// Which of the sides of `corners` lie along a side of `cell`.
    static func sidesOnCell(_ corners: [CGPoint], _ cell: [CGPoint]) -> [Bool] {
        let near = 1e-4 * max(cell.map { Double(hypot($0.x, $0.y)) }.max() ?? 1, 1)
        return corners.indices.map { index in
            let a = corners[index], edge = corners[(index + 1) % corners.count] - a, length = edge.length
            guard length > near else { return false }
            func off(_ point: CGPoint) -> Double { abs(Double((point.x - a.x) * edge.dy - (point.y - a.y) * edge.dx)) / length }
            return cell.indices.contains { off(cell[$0]) < near && off(cell[($0 + 1) % cell.count]) < near }
        }
    }
}

/// The compute pass that draws a picture in every instance, sampled once
/// from its own pixels (docs/pattern-designer.md, "No seams"): cut to the
/// cells by sharing each pixel among the instances that have its points,
/// or whole, one over another in their order.
enum PatternPictures {
    private final class Shared: PatternStage.Work {
        let raster: PatternRaster
        let artRect: CGRect
        let isSmaller: Bool
        var parameters: PatternKernels.Picture
        let instances: MTLBuffer
        let starts: MTLBuffer
        let list: MTLBuffer
        let cell: [SIMD4<Float>]
        let edges: [SIMD4<Float>]
        let colorings: MTLBuffer

        init?(
            _ parameters: PatternKernels.Picture, on raster: PatternRaster, art: CGRect, instances: [PatternKernels.Instance],
            starts: [UInt32], list: [UInt32], cell: [SIMD4<Float>], edges: [SIMD4<Float>], colorings: [simd_float3x3], hasOwn: Bool
        ) {
            func buffer<T: BitwiseCopyable>(_ values: [T]) -> MTLBuffer? {
                MetalDevice.shared?.makeBuffer(bytes: values, length: max(values.count, 1) * MemoryLayout<T>.stride, options: .storageModeShared)
            }
            // Rippling, there is a coloring for each instance.
            guard let instances = buffer(instances), let starts = buffer(starts), let list = buffer(list.isEmpty ? [0] : list),
                  let colorings = buffer(colorings)
            else { return nil }
            self.parameters = parameters
            self.raster = raster
            artRect = art
            isSmaller = parameters.level > 0
            self.instances = instances
            self.starts = starts
            self.list = list
            self.cell = cell
            self.edges = edges
            self.colorings = colorings
            super.init(kernel: hasOwn ? "patternOwned" : "patternPicture", inputs: hasOwn ? 2 : 1)
        }

        override func read(_ index: Int, for output: CGRect) -> CGRect { artRect }

        /// The inputs as they are, or where instances are smaller than
        /// them, copies with their smaller sizes.
        override func art(_ inputs: [any CIImageProcessorInput], _ buffer: MTLCommandBuffer) -> [MTLTexture] {
            inputs.prefix(Int(self.inputs)).compactMap { art($0, buffer) }
        }

        private func art(_ input: any CIImageProcessorInput, _ buffer: MTLCommandBuffer) -> MTLTexture? {
            guard let texture = input.metalTexture else { return nil }
            let width = Int(input.region.width), height = Int(input.region.height)
            guard isSmaller || texture.width != width || texture.height != height else { return texture }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: texture.pixelFormat, width: width, height: height, mipmapped: isSmaller
            )
            descriptor.usage = [.shaderRead]
            descriptor.storageMode = .private
            guard let copy = buffer.device.makeTexture(descriptor: descriptor), let encoder = buffer.makeBlitCommandEncoder() else { return texture }
            encoder.copy(
                from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: copy, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin()
            )
            if isSmaller, copy.mipmapLevelCount > 1 { encoder.generateMipmaps(for: copy) }
            encoder.endEncoding()
            return copy
        }

        override func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {
            var parameters = parameters
            parameters.start = raster.start(of: output.region)
            encoder.setBuffer(instances, offset: 0, index: 0)
            encoder.setBuffer(starts, offset: 0, index: 1)
            encoder.setBuffer(list, offset: 0, index: 2)
            encoder.setBytes(cell, length: cell.count * MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.setBytes(edges, length: edges.count * MemoryLayout<SIMD4<Float>>.stride, index: 4)
            encoder.setBytes(&parameters, length: MemoryLayout<PatternKernels.Picture>.stride, index: 5)
            encoder.setBuffer(colorings, offset: 0, index: 6)
            encoder.setTexture(art.first, index: 0)
            encoder.setTexture(output.metalTexture, index: 1)
            if art.count > 1 { encoder.setTexture(art[1], index: 2) }
        }
    }

    /// The side of the blocks the instances are sorted into.
    private static let block = 16

    /// Each side of a ring of `corners` as its outward direction, how far
    /// out it is, and whether it is `carried` on.
    private static func sides(_ corners: [CGPoint], carried: [Bool]? = nil) -> [SIMD4<Float>] {
        let turn = PatternGeometry.signedArea(corners) < 0 ? -1.0 : 1.0
        return corners.indices.map { index in
            let a = corners[index], edge = corners[(index + 1) % corners.count] - a, length = max(edge.length, 1e-12)
            let out = CGVector(dx: Double(edge.dy) / length * turn, dy: -Double(edge.dx) / length * turn)
            return SIMD4(Float(out.dx), Float(out.dy), Float(out.dx * a.x + out.dy * a.y), carried?[index] == true ? 1 : 0)
        }
    }

    /// With `own`, where the art of an instance is, as large as `picture`: a
    /// pixel is then the last drawn's that has art there, and only what none
    /// has goes by the cells. An instance that doesn't show still has its
    /// place, or its neighbors' art would be taken for what is there. With
    /// `overlaps`, cells that a ripple has moved lie one over another, or part.
    static func image(
        _ picture: PatternPicture, of geometry: PatternGeometry, for instances: [PlacedInstance], colorings: [ColorChange] = [.none],
        isCut: Bool, own: CIImage? = nil, overlaps: Bool = false, on raster: PatternRaster
    ) -> CIImage? {
        let extent = picture.image.extent
        guard !instances.isEmpty, raster.width > 0, raster.height > 0, !extent.isInfinite, extent.width >= 1, extent.height >= 1,
              abs(picture.place.a * picture.place.d - picture.place.b * picture.place.c) > 1e-12
        else { return nil }
        let toArt = picture.place.inverted()
        /// Which of the picture's smaller sizes is read, by how many of its
        /// pixels one of the raster's is across, at most.
        func level(_ back: CGAffineTransform) -> Float {
            let step = back.concatenating(toArt)
            let across = max(hypot(Double(step.a), Double(step.b)), hypot(Double(step.c), Double(step.d)))
            return across > 1 ? Float(log2(across)) : 0
        }
        // Every instance's is the same, being only turned or flipped, but for
        // those a ripple has changed.
        let same = level(instances[0].transform.inverted())
        let columns = (raster.width + block - 1) / block, rows = (raster.height + block - 1) / block
        let box = isCut && own == nil ? geometry.cellBox : picture.box
        let boxes = instances.map { box.applying($0.transform).insetBy(dx: -2, dy: -2) }
        let (starts, list) = PatternFill.binned(boxes, side: block, columns: columns, rows: rows)
        let placed = instances.map { instance in
            let back = instance.transform.inverted()
            return PatternKernels.Instance(
                inverse: SIMD4(Float(back.a), Float(back.c), Float(back.b), Float(back.d)),
                origin: SIMD2(Float(instance.transform.tx), Float(instance.transform.ty)), coloring: UInt32(instance.coloring),
                opacity: Float(instance.opacity), level: overlaps ? level(back) : same
            )
        }
        let corners = picture.corners
        let carried = picture.carries ? PatternPicture.sidesOnCell(corners, geometry.corners) : nil
        let parameters = PatternKernels.Picture(
            toArt: SIMD4(Float(toArt.a), Float(toArt.c), Float(toArt.b), Float(toArt.d)), toArtOffset: SIMD2(Float(toArt.tx), Float(toArt.ty)),
            artSize: SIMD2(Float(extent.width), Float(extent.height)), start: .zero, columns: UInt32(columns), block: UInt32(block),
            cellSides: UInt32(geometry.corners.count), isCut: isCut ? overlaps ? 2 : 1 : 0, level: placed.map(\.level).max() ?? 0,
            opacity: Float(picture.opacity), colorings: UInt32(colorings.count)
        )
        guard let work = Shared(
            parameters, on: raster, art: extent, instances: placed, starts: starts, list: list, cell: sides(geometry.corners),
            edges: sides(corners, carried: carried), colorings: colorings.map(\.sampled), hasOwn: own != nil
        ) else { return nil }
        return PatternStage.image(work, over: raster.rect, from: [picture.image] + (own.map { [$0] } ?? []))
    }
}
