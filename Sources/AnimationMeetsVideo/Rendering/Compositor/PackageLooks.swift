import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import Synchronization

/// The kernels of effect packages (see docs/effect-packages.md), each
/// compiled once from its package's source with the looks' shared
/// functions (`LookKernels.prelude`) in front. Each package's is compiled
/// on its own, as each built-in look's is, so Core Image can't mistake one
/// for another.
enum PackageKernels {
    private enum Outcome {
        case compiled(CIKernel)
        case failed(String)
    }

    /// By package ID and content hash, so a changed package compiles again.
    private static let outcomes = Mutex<[String: Outcome]>([:])

    /// The package's kernel, compiled the first time it is asked for; nil
    /// when it doesn't compile, and its look leaves the picture as it is.
    /// Nil, and nothing compiled, for a package from outside the app the
    /// person hasn't approved as it is (`EffectApproval`, decision D8):
    /// its kernel is code for the GPU.
    static func kernel(for package: EffectPackage) -> CIKernel? {
        guard EffectApproval.shared.allows(package) else { return nil }
        if case .compiled(let kernel) = outcome(for: package) { return kernel }
        return nil
    }

    /// Why the package's kernel doesn't compile, or nil when it does,
    /// compiling it the first time it is asked for; nil, and nothing
    /// compiled, for one not approved.
    static func problem(for package: EffectPackage) -> String? {
        guard EffectApproval.shared.allows(package) else { return nil }
        if case .failed(let message) = outcome(for: package) { return message }
        return nil
    }

    /// Why the package's kernel didn't compile, if it has been compiled; so
    /// a view can ask without waiting for a compile.
    static func knownProblem(for package: EffectPackage) -> String? {
        if case .failed(let message)? = outcomes.withLock({ $0[key(package)] }) { return message }
        return nil
    }

    private static func key(_ package: EffectPackage) -> String { package.id + "#" + package.contentHash }

    private static func outcome(for package: EffectPackage) -> Outcome {
        let key = key(package)
        if let known = outcomes.withLock({ $0[key] }) { return known }
        let outcome = compile(package)
        outcomes.withLock { $0[key] = outcome }
        if case .failed(let message) = outcome {
            NSLog("%@", "The kernel of effect package \(package.id) couldn't be compiled: \(message)")
        }
        return outcome
    }

    private static func compile(_ package: EffectPackage) -> Outcome {
        let kernels: [CIKernel]
        do {
            kernels = try CIKernel.kernels(withMetalString: prelude + package.kernelSource)
        } catch {
            let message = linesBefore.flatMap { compilerMessage(error, file: package.kernelFile, linesBefore: $0) }
            return .failed(message ?? error.localizedDescription)
        }
        let function = package.kernelFunction
        guard let kernel = kernels.first(where: { $0.name == function }) else {
            return .failed("No kernel \"\(function)\" was compiled; it must be marked extern \"C\" [[stitchable]].")
        }
        let type: EffectPackage.KernelType = kernel is CIColorKernel ? .color : kernel is CIWarpKernel ? .warp : .general
        guard type == package.kernelType else {
            return .failed("\(function) is a \(type.rawValue) kernel, not the \(package.kernelType.rawValue) kernel effect.json says.")
        }
        return .compiled(kernel)
    }

    private static let prelude = LookKernels.prelude + "\n"

    /// How many lines the compiler counts before a package's kernel: the
    /// prelude's, and those Core Image puts before the source, which it
    /// doesn't say. Found once, from where an error on the kernel's first
    /// line is reported.
    private static let linesBefore: Int? = {
        do {
            _ = try CIKernel.kernels(withMetalString: prelude + "#error amvFirstLine\n")
        } catch {
            var current: NSError? = error as NSError
            while let error = current, error.domain != "MTLLibraryErrorDomain" {
                current = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            let reported = current?.localizedDescription.firstMatch(of: /program_source:(\d+):\d+: error: amvFirstLine/)
            return reported.flatMap { Int($0.output.1) }.map { $0 - 1 }
        }
        return nil
    }()

    /// The Metal compiler's first error inside `error`, Core Image's being
    /// only a code, as "kernel.metal:3:12: use of undeclared identifier":
    /// its line counted in `file`, less the `linesBefore` it was compiled
    /// after. With how many more errors there were, if any.
    static func compilerMessage(_ error: Error, file: String, linesBefore: Int) -> String? {
        var current: NSError? = error as NSError
        while let error = current, error.domain != "MTLLibraryErrorDomain" {
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        guard let output = current?.localizedDescription else { return nil }
        let pattern = /program_source:(\d+):(\d+): error: (.*)/
        let errors = output.split(separator: "\n").compactMap { $0.wholeMatch(of: pattern) }
        guard let first = errors.first, let line = Int(first.output.1) else { return nil }
        let place = line > linesBefore ? "\(file):\(line - linesBefore):\(first.output.2)" : file
        let more = errors.count > 1 ? " (and \(errors.count - 1) more)" : ""
        return "\(place): \(first.output.3)\(more)"
    }
}

/// Draws a look whose kind comes from an effect package: its arguments
/// evaluated from the step, then its kernel, then its filters.
enum PackageLookRenderer {
    /// The most passes a package's repeat may draw.
    static let mostPasses = 256

    /// Where a look reading other moments of the footage gets them.
    struct Moments {
        /// The picture reaching the step this long before; nil where the
        /// composition has none.
        var earlier: (CMTime) -> CIImage?
        var frameDuration: CMTime
        /// Whether the viewer is playing, when a repeated look draws less.
        var isPlaying: Bool
    }

    /// `picture` with `step` drawn on it, as `LookRenderer.apply` draws a
    /// built-in look: a color kernel over `region` (a generator, with
    /// nothing there, over `canvas`); a general kernel over `region` with
    /// its edges repeating, or over `canvas` transparent past them; a warp
    /// over `canvas`. The picture as it is if the kernel didn't compile.
    /// `pictures` are its input and Against picture by ID (one it doesn't
    /// have transparent), `flags` say which it has (`hasInput`), and
    /// `moments` give the footage at other times. A repeated look draws
    /// once per pass, each over what the last made. A linear look gets its
    /// pictures as light and gives its result back encoded.
    static func apply(
        _ package: EffectPackage, _ step: LookStep, to encoded: CIImage, over region: CGRect, canvas: CGRect,
        frame: CGRect, scale: CGFloat, space: ProjectColorSpace, pictures: [String: CIImage] = [:], flags: [String: Double] = [:],
        moments: Moments? = nil
    ) -> CIImage {
        // Core Image leaves what it makes to the pool, which the frame's
        // empties only once it is drawn: with a pool of its own, the
        // picture a repeated look was drawn on goes as soon as the next has
        // been drawn from it, not one for every look of the frame.
        let draw = {
            drawn(
                package, step, on: encoded, over: region, canvas: canvas, frame: frame, scale: scale, space: space,
                pictures: pictures, flags: flags, moments: moments
            )
        }
        return package.repeats == nil ? draw() : autoreleasepool(invoking: draw)
    }

    private static func drawn(
        _ package: EffectPackage, _ step: LookStep, on encoded: CIImage, over region: CGRect, canvas: CGRect,
        frame: CGRect, scale: CGFloat, space: ProjectColorSpace, pictures: [String: CIImage], flags: [String: Double],
        moments: Moments?
    ) -> CIImage {
        guard let kernel = PackageKernels.kernel(for: package) else { return encoded }
        let spaceIndex = Float(space.gradingSpaceIndex)
        let read = { (image: CIImage) in package.linear ? LinearLight.toLinear(image, space: spaceIndex) : image }
        // A repeated look reads this picture on every pass. A frame Core
        // Image draws in tiles works out again, for each tile of each
        // pass, all of what reaches it that the pass reads, so after
        // another repeated look the work multiplied: seconds a frame and
        // 18 GB (F186 in docs/code-review-notes.md). Drawn first, it is
        // only read. Not after every pass too: at 4K that was far slower.
        let picture = package.repeats == nil ? read(encoded)
            : DrawnPicture.drawn(read(encoded), within: kept(canvas, around: frame)) ?? read(encoded)
        let frameDuration = moments.map { $0.frameDuration.seconds > 0 ? $0.frameDuration : CMTime(value: 1, timescale: 24) }
            ?? CMTime(value: 1, timescale: 24)
        var values = Values(
            package: package, step: step, frame: frame, canvas: canvas, scale: scale, frameDuration: frameDuration.seconds, extra: flags
        )
        func pass(over drawn: CIImage) -> CIImage {
            // Each moment as of this pass; the picture reaching the step for
            // no delay, or for one the composition hasn't where it says so.
            let others: [CIImage] = package.pictures.map { wanted in
                // A curve's table, from the step's numbers, never as light.
                if wanted.source == .curve, let control = wanted.control {
                    let numbers = step.numbers[control] ?? package.controls.first { $0.kind == control }?.defaultValues ?? []
                    return ToneCurveTable.image(ToneCurve(values: numbers))
                }
                guard wanted.source == .moment, let delay = wanted.delay else { return pictures[wanted.id].map(read) ?? CIImage(color: .clear) }
                let frames = (delay.number(values) / frameDuration.seconds).rounded()
                // A package's delay is an expression: one far beyond any
                // moment kept (or not a number) trapped turning into Int32.
                guard frames > 0, frames < Double(Int32.max) else { return picture }
                let earlier = moments?.earlier(CMTimeMultiply(frameDuration, multiplier: Int32(frames)))
                return earlier.map(read) ?? (wanted.missingIsPicture ? picture : CIImage(color: .clear))
            }
            return draw(kernel, package, step, values, drawn, others, region: region, canvas: canvas, space: space)
        }
        let written = { (image: CIImage) in package.linear ? LinearLight.fromLinear(image, space: spaceIndex) : image }
        guard let repeats = package.repeats else { return written(pass(over: picture)) }
        let playing = moments?.isPlaying ?? false
        let indexExpression = playing ? repeats.indexWhilePlaying ?? repeats.index : repeats.index
        let count = passes(repeats, values, playing: playing)
        var result = repeats.startsClear ? CIImage(color: .clear).cropped(to: canvas) : picture
        for n in 0..<count {
            values.extra["pass"] = Double(n)
            values.extra["passes"] = Double(count)
            values.extra["index"] = indexExpression?.number(values) ?? Double(n)
            result = pass(over: result)
        }
        return written(result)
    }

    /// The part of `canvas` a repeated look's picture is kept over: all of
    /// it, less two pixels at the edges of its margins on a side exactly
    /// as large as a Metal texture may be, which an 8K frame's (8192) is.
    /// What was drawn from a picture that size took 74 GB for a frame in
    /// place of 12, and one a little smaller or larger doesn't (F190 in
    /// docs/code-review-notes.md). Without margins nothing is taken off,
    /// as it would be the frame's own edge.
    static func kept(_ canvas: CGRect, around frame: CGRect) -> CGRect {
        let largestTexture: CGFloat = 16_384
        var kept = canvas
        if canvas.width == largestTexture, frame.width <= canvas.width - 4 { kept = kept.insetBy(dx: 2, dy: 0) }
        if canvas.height == largestTexture, frame.height <= canvas.height - 4 { kept = kept.insetBy(dx: 0, dy: 2) }
        return kept
    }

    private static func passes(_ repeats: EffectPackage.Repeat, _ values: Values, playing: Bool) -> Int {
        let count = playing ? repeats.countWhilePlaying ?? repeats.count : repeats.count
        // An expression too: infinity trapped in Int(), and 10^8 passes hung
        // the drawing. The packages that ship repeat a few dozen at most.
        let wanted = count.number(values)
        return wanted.isFinite ? Int(min(max(wanted, 0), Double(mostPasses))) : 0
    }

    /// How many passes `step` draws, at full quality; 1 for a look that
    /// doesn't repeat. What `FrameMemory` counts.
    static func passes(of package: EffectPackage, _ step: LookStep, frame: CGRect, canvas: CGRect, scale: CGFloat) -> Int {
        guard let repeats = package.repeats else { return 1 }
        let values = Values(package: package, step: step, frame: frame, canvas: canvas, scale: scale, frameDuration: 1.0 / 24, extra: [:])
        return passes(repeats, values, playing: false)
    }

    /// One drawing of the kernel over `picture`, with its other pictures.
    private static func draw(
        _ kernel: CIKernel, _ package: EffectPackage, _ step: LookStep, _ values: Values, _ picture: CIImage, _ pictures: [CIImage],
        region: CGRect, canvas: CGRect, space: ProjectColorSpace
    ) -> CIImage {
        var arguments = package.arguments.map { kernelArgument($0.evaluate(values)) }
        if package.hasAmount { arguments.append(Float(step.amount)) }
        let spaceIndex = Float(space.gradingSpaceIndex)
        let reach = package.reach.map { CGFloat($0.number(values)) }
        let clear = CIImage(color: .clear)

        var drawn: CIImage
        switch package.kernelType {
        case .color:
            var region = region.integral
            if region.isEmpty, package.generates { region = canvas.integral }
            guard !region.isEmpty, !region.isInfinite, let color = kernel as? CIColorKernel else { return picture }
            // A generator draws where nothing was too.
            let input = package.generates ? picture.composited(over: clear).cropped(to: region) : picture.cropped(to: region)
            guard let image = color.apply(extent: region, arguments: [input, spaceIndex] + arguments) else { return picture }
            drawn = image
        case .general:
            let extent: CGRect
            let input: CIImage
            if package.readsOnlyItsPixel {
                // Each pixel where it is, as a color kernel draws.
                extent = region.integral
                guard !extent.isEmpty, !extent.isInfinite else { return picture }
                input = picture.cropped(to: extent)
            } else if package.edges == .clamped {
                extent = region.integral
                guard !extent.isEmpty, !extent.isInfinite else { return picture }
                input = picture.cropped(to: extent).clampedToExtent()
            } else {
                extent = canvas.integral
                input = picture.composited(over: clear).cropped(to: canvas)
            }
            // The others, as the picture is past its edges: transparent. A
            // curve's table is read whole, wherever it lies.
            let others: [Any] = zip(package.pictures, pictures).map { wanted, image in
                wanted.source == .curve ? image : image.composited(over: clear).cropped(to: canvas)
            }
            let tables = Dictionary(uniqueKeysWithValues: zip(package.pictures, pictures).enumerated()
                .filter { $0.element.0.source == .curve }.map { (Int32($0.offset + 1), $0.element.1.extent) })
            let image = kernel.apply(
                extent: extent,
                roiCallback: { index, rect in
                    if let table = tables[index] { return table }
                    if package.readsOnlyItsPixel { return rect }
                    return reach.map { rect.insetBy(dx: -abs($0) - 1, dy: -abs($0) - 1) } ?? canvas
                },
                arguments: [input, spaceIndex] + others + arguments
            )
            guard let image else { return picture }
            drawn = image.cropped(to: extent)
        case .warp:
            guard let warp = kernel as? CIWarpKernel else { return picture }
            let input = picture.composited(over: clear).cropped(to: canvas)
            let image = warp.apply(
                extent: canvas.integral,
                roiCallback: { _, rect in reach.map { rect.insetBy(dx: -abs($0) - 1, dy: -abs($0) - 1) } ?? canvas },
                image: input, arguments: arguments
            )
            guard let image else { return picture }
            drawn = image
        }

        for filter in package.after where filter.when.map({ $0.number(values) != 0 }) ?? true {
            var parameters: [String: Any] = [:]
            for (key, value) in filter.parameters { parameters[key] = filterParameter(value.evaluate(values)) }
            if filter.edges == .clamped {
                // The picture's edges repeat, so a blur doesn't fade them
                // into the transparency past them; kept to the picture.
                let kept = region.integral.intersection(drawn.extent)
                guard !kept.isEmpty, !kept.isInfinite else { continue }
                drawn = drawn.cropped(to: kept).clampedToExtent().applyingFilter(filter.name, parameters: parameters).cropped(to: kept)
            } else {
                drawn = drawn.applyingFilter(filter.name, parameters: parameters).cropped(to: drawn.extent)
            }
        }
        return drawn
    }

    /// One number as a `float`, several as a vector of their count.
    private static func kernelArgument(_ value: [Double]) -> Any {
        value.count == 1 ? Float(value[0]) : CIVector(values: value.map { CGFloat($0) }, count: value.count)
    }

    private static func filterParameter(_ value: [Double]) -> Any {
        value.count == 1 ? NSNumber(value: value[0]) : CIVector(values: value.map { CGFloat($0) }, count: value.count)
    }

    /// What a package's expressions read: its controls from the step (a
    /// control turned off or deleted at its default), and the frame's
    /// sizes and time. Read from the package, not the registry, as frames
    /// are drawn away from any task.
    private struct Values: EffectExpression.Values {
        let package: EffectPackage
        let step: LookStep
        let frame: CGRect
        let canvas: CGRect
        let scale: CGFloat
        /// The timeline's frame, in seconds.
        let frameDuration: Double
        /// Whether it has its pictures (`hasInput`, `hasAgainst`), and a
        /// repeated look's `pass`, `passes` and `index`.
        var extra: [String: Double]

        private func definition(_ name: String) -> ControlDefinition? {
            let kind = ControlKind(package: package.id, control: name)
            return package.controls.first { $0.kind == kind }
        }

        func value(_ name: String) -> [Double] {
            switch name {
            case "seconds": return [step.seconds]
            // Thousandths of a second, so each frame of any rate differs,
            // as the built-in looks count frames.
            case "frame": return [(step.seconds * 1000).rounded()]
            case "scale": return [Double(scale)]
            case "frameWidth": return [Double(frame.width)]
            case "frameHeight": return [Double(frame.height)]
            case "frameCenter": return [Double(frame.midX), Double(frame.midY)]
            case "canvasWidth": return [Double(canvas.width)]
            case "canvasHeight": return [Double(canvas.height)]
            case "pi": return [.pi]
            case "frameDuration": return [frameDuration]
            case _ where extra[name] != nil: return [extra[name]!]
            default:
                guard let definition = definition(name) else { return [0] }
                let numbers = step.numbers[definition.kind] ?? definition.defaultValues
                // Read by position (`center`, vector expressions), so a value
                // of another count would read a neighbor's or past the end.
                assert(
                    definition.isCurve || numbers.count == definition.defaultValues.count,
                    "\(definition.kind.rawValue) holds \(numbers.count) numbers, not \(definition.defaultValues.count): it wasn't fitted (Effect.fitToPackage)"
                )
                return numbers
            }
        }

        /// A point's offset from the middle of the frame, in the timeline's
        /// pixels with down positive, as a position in output pixels.
        func center(_ name: String) -> [Double] {
            let offset = value(name)
            return [Double(frame.midX) + offset[0] * Double(scale), Double(frame.midY) - offset[1] * Double(scale)]
        }

        func index(_ name: String) -> Double {
            guard let definition = definition(name) else { return 0 }
            let choice = step.choices[definition.kind] ?? definition.defaultChoice
            return Double(definition.choiceOptions.firstIndex { $0.id == choice } ?? 0)
        }
    }
}
