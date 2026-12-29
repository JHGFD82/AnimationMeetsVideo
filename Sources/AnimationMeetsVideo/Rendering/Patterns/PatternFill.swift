import CoreGraphics
import CoreImage
import Foundation
import Metal
import os

/// Memory the fills are drawn into by the processor and read from by the
/// GPU, kept from frame to frame: making it anew took longer than filling
/// it.
final class PatternMemory: @unchecked Sendable {
    static let shared = PatternMemory()
    /// The bytes kept while none of them is in use: about what a few layers
    /// at 4K take.
    static let budget = 512 << 20

    /// A stretch of it, given back when it is let go.
    final class Stretch {
        let buffer: MTLBuffer

        fileprivate init(_ buffer: MTLBuffer) { self.buffer = buffer }

        deinit { PatternMemory.shared.giveBack(buffer) }
    }

    private let kept = OSAllocatedUnfairLock(uncheckedState: [MTLBuffer]())

    private init() {
        MemoryWatch.shared.add(self) { [weak self] in self?.kept.withLockUnchecked { $0 = [] } }
    }

    func stretch(_ bytes: Int) -> Stretch? {
        let found = kept.withLockUnchecked { kept in
            kept.lastIndex { $0.length == bytes }.map { kept.remove(at: $0) }
        }
        return (found ?? MetalDevice.shared?.makeBuffer(length: bytes, options: .storageModeShared)).map(Stretch.init)
    }

    private func giveBack(_ buffer: MTLBuffer) {
        kept.withLockUnchecked { kept in
            kept.append(buffer)
            var bytes = kept.reduce(0) { $0 + $1.length }
            while bytes > Self.budget, !kept.isEmpty { bytes -= kept.removeFirst().length }
        }
    }
}

/// The union fill: a part of the art filled for all its instances at once,
/// so the edges they share are inside one shape and are no edges at all
/// (docs/pattern-designer.md, "Filling paths").
enum PatternFill {
    private final class Fill: PatternStage.Work {
        var parameters: PatternKernels.Fill
        let raster: PatternRaster
        let covered: PatternMemory.Stretch
        let color: PatternMemory.Stretch?
        let share: PatternMemory.Stretch?

        init(
            _ parameters: PatternKernels.Fill, on raster: PatternRaster, covered: PatternMemory.Stretch, color: PatternMemory.Stretch?,
            share: PatternMemory.Stretch?
        ) {
            self.parameters = parameters
            self.raster = raster
            self.covered = covered
            self.color = color
            self.share = share
            super.init(kernel: "patternFill", inputs: 0)
        }

        override func encode(
            _ encoder: MTLComputeCommandEncoder, inputs: [any CIImageProcessorInput], art: [MTLTexture], output: any CIImageProcessorOutput
        ) {
            var parameters = parameters
            parameters.start = raster.start(of: output.region)
            encoder.setBuffer(covered.buffer, offset: 0, index: 0)
            encoder.setBuffer(color?.buffer ?? covered.buffer, offset: 0, index: 1)
            encoder.setBuffer(share?.buffer ?? covered.buffer, offset: 0, index: 2)
            encoder.setBytes(&parameters, length: MemoryLayout<PatternKernels.Fill>.stride, index: 3)
            encoder.setTexture(output.metalTexture, index: 0)
        }
    }

    /// `paths` filled for `instances`, in their order, or for a cut layer
    /// `added` up. Nil when there is nothing to fill.
    /// `resting` is a cell to be covered where an instance was before a ripple
    /// made it larger (`PlacedInstance.resting`). Grown by very little, two
    /// instances' edges are almost on each other, and are rounded apart.
    static func image(
        _ paths: PatternPaths, of part: PatternArt.Part, for instances: [PlacedInstance], colorings: [ColorChange] = [.none], added: Bool,
        resting: CGPath? = nil, on raster: PatternRaster
    ) -> CIImage? {
        guard !instances.isEmpty, raster.width > 0, raster.height > 0 else { return nil }
        let pixels = raster.width * raster.height
        // Fading, an instance is a see-through paint: how much color there is
        // is told from how much is covered.
        let isSeeThrough = part.isSeeThrough || instances.contains { $0.opacity != 1 }
        let flat = isSeeThrough || colorings.count > 1 ? nil : paths.flatColor
        guard let covered = PatternMemory.shared.stretch(pixels * 4) else { return nil }
        let color = flat == nil ? PatternMemory.shared.stretch(pixels * 8) : nil
        let share = isSeeThrough ? PatternMemory.shared.stretch(pixels * 4) : nil
        guard flat != nil || color != nil, !isSeeThrough || share != nil else { return nil }
        fill(paths, for: instances, colorings: colorings, added: added, resting: resting, on: raster, covered: covered.buffer, color: color?.buffer, share: share?.buffer)
        let parameters = PatternKernels.Fill(
            start: .zero, width: UInt32(raster.width), kind: flat != nil ? 0 : isSeeThrough ? 2 : 1,
            color: flat.map { SIMD4(Float($0[0]), Float($0[1]), Float($0[2]), 1) } ?? .zero, opacity: Float(part.alpha)
        )
        return PatternStage.image(Fill(parameters, on: raster, covered: covered, color: color, share: share), over: raster.rect)
    }

    /// The blocks' side: smaller where there are many instances, whose
    /// points a fill takes the square of.
    static func blockSide(instances: Int) -> Int { instances > 8000 ? 64 : 128 }

    private struct Bins {
        var starts: [Int]
        var list: [Int32]
    }

    /// Which of `boxes` reach each block, in their order.
    private static func bins(_ boxes: [CGRect], side: Int, columns: Int, rows: Int) -> Bins {
        func blocks(_ box: CGRect) -> (x: ClosedRange<Int>, y: ClosedRange<Int>)? {
            guard box.maxX >= 0, box.maxY >= 0, box.minX.isFinite, box.maxX.isFinite, box.minY.isFinite, box.maxY.isFinite else { return nil }
            let limitX = Double(columns * side), limitY = Double(rows * side)
            guard box.minX < limitX, box.minY < limitY else { return nil }
            let x0 = Int(max(0, box.minX)) / side, x1 = Int(min(limitX - 1, box.maxX)) / side
            let y0 = Int(max(0, box.minY)) / side, y1 = Int(min(limitY - 1, box.maxY)) / side
            return (x0...max(x0, x1), y0...max(y0, y1))
        }
        var starts = [Int](repeating: 0, count: columns * rows + 1)
        for box in boxes {
            guard let (xs, ys) = blocks(box) else { continue }
            for y in ys { for x in xs { starts[y * columns + x + 1] += 1 } }
        }
        for index in 1..<starts.count { starts[index] += starts[index - 1] }
        var next = starts, list = [Int32](repeating: 0, count: starts[starts.count - 1])
        for (index, box) in boxes.enumerated() {
            guard let (xs, ys) = blocks(box) else { continue }
            for y in ys {
                for x in xs {
                    list[next[y * columns + x]] = Int32(index)
                    next[y * columns + x] += 1
                }
            }
        }
        return Bins(starts: starts, list: list)
    }

    /// The same for the GPU.
    static func binned(_ boxes: [CGRect], side: Int, columns: Int, rows: Int) -> (starts: [UInt32], list: [UInt32]) {
        let bins = bins(boxes, side: side, columns: columns, rows: rows)
        return (bins.starts.map(UInt32.init), bins.list.map(UInt32.init))
    }

    private struct Memory: @unchecked Sendable {
        var covered: UnsafeMutableRawPointer
        var color: UnsafeMutableRawPointer?
        var share: UnsafeMutableRawPointer?
    }

    /// A paint, its color made once rather than for each instance.
    private struct Paint {
        var paint: PatternArt.Paint
        var color: CGColor

        init(_ paint: PatternArt.Paint) {
            self.paint = paint
            let c = paint.color
            color = CGColor(colorSpace: ShapeRendering.space, components: [c[0], c[1], c[2], 1]) ?? PatternFill.black
        }
    }

    private struct Job: @unchecked Sendable {
        var paths: PatternPaths
        var instances: [PlacedInstance]
        var bins: Bins
        /// The paint of each of the paths' shapes, for each coloring.
        var paints: [[Paint]]
        var resting: CGPath?
        var restingReversed: CGPath?
    }

    private static let gray = CGColorSpaceCreateDeviceGray()
    private static let black = CGColor(colorSpace: ShapeRendering.space, components: [0, 0, 0, 1]) ?? CGColor(gray: 0, alpha: 1)

    private static func fill(
        _ paths: PatternPaths, for instances: [PlacedInstance], colorings: [ColorChange], added: Bool, resting: CGPath?, on raster: PatternRaster,
        covered: MTLBuffer, color: MTLBuffer?, share: MTLBuffer?
    ) {
        let width = raster.width, height = raster.height
        let side = blockSide(instances: instances.count)
        let columns = (width + side - 1) / side, rows = (height + side - 1) / side
        let boxes = instances.map { paths.box.applying($0.transform).insetBy(dx: -1, dy: -1) }
        let job = Job(
            paths: paths, instances: instances, bins: bins(boxes, side: side, columns: columns, rows: rows),
            paints: colorings.map { change in paths.shapes.map { Paint(change == .none ? $0.paint : $0.paint.changed(by: change)) } },
            resting: resting, restingReversed: resting?.reversedDirection()
        )
        let memory = Memory(covered: covered.contents(), color: color?.contents(), share: share?.contents())
        DispatchQueue.concurrentPerform(iterations: columns * rows) { block in
            autoreleasepool {
                let x = block % columns * side, y = block / columns * side
                fillBlock(
                    job, CGRect(x: x, y: y, width: min(side, width - x), height: min(side, height - y)), width: width,
                    of: job.bins.starts[block]..<job.bins.starts[block + 1], added: added, into: memory
                )
            }
        }
    }

    /// Covers `block` as the opaque paints in `color` do, if they leave no
    /// pixel of it covered in part; false, with nothing done, if they do.
    /// That spares joining every instance's paths, which takes about the
    /// square of their points, wherever art covers the plane. Part of a block
    /// isn't filled alone: Core Graphics rounds an edge otherwise there.
    private static func cover(_ block: CGRect, asIn color: UnsafeMutableRawPointer, width: Int, into covered: UnsafeMutableRawPointer) -> Bool {
        let colors = color.assumingMemoryBound(to: UInt16.self), covered = covered.assumingMemoryBound(to: Float.self)
        let one = Float16(1).bitPattern
        let rows = Int(block.minY)..<Int(block.maxY), columns = Int(block.minX)..<Int(block.maxX)
        for row in rows {
            for pixel in (row * width + columns.lowerBound)..<(row * width + columns.upperBound) {
                let alpha = colors[pixel * 4 + 3]
                guard alpha == one || alpha == 0 else { return false }
            }
        }
        for row in rows {
            for pixel in (row * width + columns.lowerBound)..<(row * width + columns.upperBound) {
                covered[pixel] = colors[pixel * 4 + 3] == one ? 1 : 0
            }
        }
        return true
    }

    /// A block's part of the pictures. Its edges are whole pixels', so none
    /// of them is smoothed.
    private static func fillBlock(_ job: Job, _ block: CGRect, width: Int, of members: Range<Int>, added: Bool, into memory: Memory) {
        let left = Int(block.minX), top = Int(block.minY), across = Int(block.width), down = Int(block.height)
        func clear(_ base: UnsafeMutableRawPointer?, _ bytes: Int) {
            guard let base else { return }
            for row in top..<(top + down) { memset(base + (row * width + left) * bytes, 0, across * bytes) }
        }
        clear(memory.covered, 4)
        clear(memory.color, 8)
        clear(memory.share, 4)
        guard !members.isEmpty else { return }
        func context(_ base: UnsafeMutableRawPointer, bytes: Int, bits: Int, _ space: CGColorSpace, _ info: UInt32) -> CGContext? {
            let context = CGContext(
                data: base + (top * width + left) * bytes, width: across, height: down, bitsPerComponent: bits, bytesPerRow: width * bytes,
                space: space, bitmapInfo: info | CGBitmapInfo.floatComponents.rawValue
            )
            // Rows from the top, y down, as the instances are placed.
            context?.translateBy(x: 0, y: CGFloat(down))
            context?.scaleBy(x: 1, y: -1)
            context?.translateBy(x: CGFloat(-left), y: CGFloat(-top))
            return context
        }
        let instances = members.map { job.instances[Int(job.bins.list[$0])] }
        let grayInfo = CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        func coverAsOne() {
            guard let whole = context(memory.covered, bytes: 4, bits: 32, gray, grayInfo) else { return }
            let joined = CGMutablePath()
            for instance in instances {
                joined.addPath(instance.isFlipped ? job.paths.coveredReversed ?? job.paths.covered : job.paths.covered, transform: instance.transform)
                if let place = instance.resting, let cell = job.resting {
                    joined.addPath(instance.isFlipped ? job.restingReversed ?? cell : cell, transform: place)
                }
            }
            whole.setFillColor(gray: 1, alpha: 1)
            whole.addPath(joined)
            whole.fillPath()
        }
        // Opaque paints laid one over another may say what is covered
        // themselves, and are asked once they are drawn.
        let isAsked = memory.color != nil && memory.share == nil && !added
        if !isAsked { coverAsOne() }
        defer {
            if isAsked, let color = memory.color, !cover(block, asIn: color, width: width, into: memory.covered) { coverAsOne() }
        }
        // Core Graphics stops at 1, and the two halves of an edge can come to
        // a little more, so what is added is added at half.
        func adding(_ context: CGContext) {
            guard added else { return }
            context.setBlendMode(.plusLighter)
            context.setAlpha(0.5)
        }
        if let base = memory.share, let share = context(base, bytes: 4, bits: 32, gray, grayInfo) {
            adding(share)
            share.setFillColor(gray: 1, alpha: 1)
            for instance in instances {
                share.saveGState()
                share.concatenate(instance.transform)
                for shape in job.paths.shapes {
                    share.addPath(instance.isFlipped ? shape.reversed ?? shape.area : shape.area)
                    share.fillPath()
                }
                share.restoreGState()
            }
        }
        let colorInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let base = memory.color, let color = context(base, bytes: 8, bits: 16, ShapeRendering.space, colorInfo) else { return }
        adding(color)
        for instance in instances {
            color.saveGState()
            color.concatenate(instance.transform)
            // Shapes laid over each other fade as one, or those under would
            // show; added up, none is over another.
            let fades = instance.opacity != 1, isGrouped = fades && !added && job.paths.shapes.count > 1
            if fades { color.setAlpha((added ? 0.5 : 1) * instance.opacity) }
            if isGrouped {
                color.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            let paints = job.paints[job.paints.indices.contains(instance.coloring) ? instance.coloring : 0]
            for (shape, paint) in zip(job.paths.shapes, paints) {
                let area = instance.isFlipped ? shape.reversed ?? shape.area : shape.area
                if memory.share != nil, !added, !isGrouped {
                    // A see-through paint takes the place of the instances
                    // before it, by how much it covers: laid over them, it
                    // would be thicker where two meet.
                    color.setBlendMode(.destinationOut)
                    color.setFillColor(black)
                    color.addPath(area)
                    color.fillPath()
                    color.setBlendMode(.plusLighter)
                }
                color.addPath(area)
                if let gradient = paint.paint.gradient {
                    color.saveGState()
                    color.clip()
                    let place = paint.paint.gradientPlace
                    color.concatenate(place)
                    GradientRendering.draw(
                        gradient, in: color, covering: shape.area.boundingBoxOfPath.applying(place.inverted()), space: ShapeRendering.space
                    )
                    color.restoreGState()
                } else {
                    color.setFillColor(paint.color)
                    color.fillPath()
                }
            }
            if isGrouped { color.endTransparencyLayer() }
            color.restoreGState()
        }
    }
}
