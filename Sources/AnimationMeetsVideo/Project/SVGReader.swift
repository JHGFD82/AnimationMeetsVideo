import CoreGraphics
import Foundation

/// Reads an SVG file into a `VectorArt` (see docs/graphic-layers.md,
/// "SVG"): its paths and basic shapes, filled and stroked in one color
/// each, with their transforms, inherited styles, `<style>` rules by tag,
/// class and ID, and `<use>` of what it defines, all applied. What it
/// can't draw (text, images, gradients, clipping, masks, filters) is named
/// in the drawing's `leftOut`, and areas painted with a gradient or
/// pattern take one of its colors.
///
/// The file is untrusted: it is read with external entities off, its
/// numbers must be finite, `<use>` can't go round in a cycle or nest past
/// a depth, and a file too large or with too many areas is refused.
enum SVGReader {
    enum Failure: LocalizedError, Equatable {
        case unreadable
        case notSVG
        case tooLarge
        case tooDetailed
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: "It couldn't be read as XML."
            case .notSVG: "It isn't an SVG drawing."
            case .tooLarge: "It is larger than \(SVGReader.largestFile / 1_000_000) MB."
            case .tooDetailed: "It has more than \(VectorArt.mostItems) shapes."
            case .empty: "It draws nothing that can be shown."
            }
        }
    }

    /// The largest file read, in bytes.
    static let largestFile = 32_000_000
    /// How deep `<use>` may refer through other `<use>`s.
    static let deepestUse = 16

    /// Whether `url` names an SVG file, by its extension.
    static func isSVG(_ url: URL) -> Bool {
        ["svg"].contains(url.pathExtension.lowercased())
    }

    static func read(_ url: URL) throws -> VectorArt {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > largestFile { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        return try read(data, name: url.deletingPathExtension().lastPathComponent)
    }

    static func read(_ data: Data, name: String) throws -> VectorArt {
        guard data.count <= largestFile else { throw Failure.tooLarge }
        guard let root = SVGTree.parse(data) else { throw Failure.unreadable }
        guard root.name == "svg" else { throw Failure.notSVG }
        var drawing = SVGDrawing(root: root)
        try drawing.draw()
        let art = VectorArt(name: name, size: drawing.size, items: drawing.items, leftOut: drawing.leftOut)
        guard !art.isEmpty else { throw Failure.empty }
        return art
    }
}

// MARK: - The XML

/// An element and what it holds, read whole before drawing, since `<use>`
/// and `<style>` can refer forward.
fileprivate final class SVGElement {
    let name: String
    let attributes: [String: String]
    var children: [SVGElement] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
}

private final class SVGTree: NSObject, XMLParserDelegate {
    private var stack: [SVGElement] = []
    private var root: SVGElement?
    private var count = 0
    private var overflowed = false

    static func parse(_ data: Data) -> SVGElement? {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        let tree = SVGTree()
        parser.delegate = tree
        guard parser.parse(), !tree.overflowed else { return nil }
        return tree.root
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        count += 1
        // Elements a drawing can't use past its areas' limit, with room for
        // the groups around them.
        if count > VectorArt.mostItems * 4 {
            overflowed = true
            parser.abortParsing()
            return
        }
        // Namespaced attributes (xlink:href) come with their prefix.
        var plain: [String: String] = [:]
        for (key, value) in attributes {
            let local = key.split(separator: ":").last.map(String.init) ?? key
            if plain[local] == nil || !key.contains(":") { plain[local] = value }
        }
        let node = SVGElement(name: elementName, attributes: plain)
        if let parent = stack.last { parent.children.append(node) } else if root == nil { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
    }
}

// MARK: - SVGDrawing

/// Walks the tree, carrying each element's inherited style and the
/// transform to the canvas, and collects its areas.
private struct SVGDrawing {
    let root: SVGElement
    var size = CGSize(width: 300, height: 150)
    var items: [VectorArt.Item] = []
    private var left = Set<String>()
    private var ids: [String: SVGElement] = [:]
    private var rules: [StyleRule] = []
    private var useDepth = 0
    private var using = Set<ObjectIdentifier>()

    init(root: SVGElement) {
        self.root = root
    }

    var leftOut: [String] { left.sorted() }

    /// What is inherited down the tree, as CSS says, with the opacity of
    /// the groups around an element, which isn't inherited but multiplies.
    struct Style {
        var fill: Paint = .color([0, 0, 0, 1])
        var fillOpacity = 1.0
        var evenOdd = false
        var stroke: Paint = .none
        var strokeOpacity = 1.0
        var strokeWidth = 1.0
        var join = StrokeJoin.miter
        var cap = StrokeCap.butt
        var miterLimit = 4.0
        var dashes: [Double] = []
        var dashOffset = 0.0
        var color: [Double] = [0, 0, 0, 1]
        var groupOpacity = 1.0
        var visible = true
        /// What the clipping paths and masks around it leave, on the
        /// canvas; nil while none cut it.
        var clip: CGPath?
        /// How much of it the masks around it show: all alike, or along
        /// a gradient's stops (their alpha).
        var coverage = 1.0
        var fade: VectorGradient?
    }

    enum Paint {
        case none
        case color([Double])
        case currentColor
        /// A `linearGradient` or `radialGradient`, laid out on what it
        /// paints when it is drawn.
        case gradient(SVGElement)
    }

    struct StyleRule {
        /// A tag, `.class`, `#id` or `tag.class`.
        var selector: String
        var declarations: [(String, String)]
        var order: Int
    }

    mutating func draw() throws {
        collectIDs(root)
        collectStyles(root)
        // The canvas: the viewBox, or the width and height, or CSS's own
        // size for an image with neither.
        let width = root.attributes["width"].flatMap(Self.length)
        let height = root.attributes["height"].flatMap(Self.length)
        var placing = CGAffineTransform.identity
        if let box = root.attributes["viewBox"].map(Self.numbers), box.count == 4, box[2] > 0, box[3] > 0 {
            size = CGSize(width: box[2], height: box[3])
            placing = CGAffineTransform(translationX: -box[0], y: -box[1])
        } else if let width, let height, width > 0, height > 0 {
            size = CGSize(width: width, height: height)
        }
        // The root's own style is inherited as a group's is.
        var style = Style()
        apply(declarations(of: root), to: &style)
        try walkChildren(of: root, style: style, transform: placing)
        if items.count > VectorArt.mostItems { throw SVGReader.Failure.tooDetailed }
    }

    private mutating func collectIDs(_ node: SVGElement) {
        if let id = node.attributes["id"], ids[id] == nil { ids[id] = node }
        for child in node.children { collectIDs(child) }
    }

    private mutating func collectStyles(_ node: SVGElement) {
        if node.name == "style" {
            rules += Self.rules(in: node.text, startingAt: rules.count)
        }
        for child in node.children { collectStyles(child) }
    }

    // MARK: Walking

    private mutating func walkChildren(of node: SVGElement, style: Style, transform: CGAffineTransform) throws {
        for child in node.children {
            try walk(child, inherited: style, transform: transform)
            if items.count > VectorArt.mostItems { throw SVGReader.Failure.tooDetailed }
        }
    }

    private mutating func walk(_ node: SVGElement, inherited: Style, transform outer: CGAffineTransform) throws {
        switch node.name {
        // Defined to be used elsewhere, or not drawn at all.
        case "defs", "symbol", "clipPath", "mask", "marker", "pattern", "linearGradient", "radialGradient",
             "title", "desc", "metadata", "style", "script", "filter", "font", "font-face":
            return
        case "text", "textPath", "tspan":
            left.insert("text")
            return
        case "image":
            left.insert("embedded images")
            return
        case "foreignObject":
            left.insert("embedded HTML")
            return
        default:
            break
        }
        let properties = declarations(of: node)
        if properties["display"] == "none" { return }
        var style = inherited
        apply(properties, to: &style)
        var transform = outer
        if let text = node.attributes["transform"] { transform = Self.transform(text).concatenating(outer) }
        for key in ["clip-path", "mask"] {
            guard let value = properties[key], value != "none", let cut = masking(value, transform: transform) else { continue }
            style.clip = style.clip.map { $0.intersection(cut.area) } ?? cut.area
            style.coverage *= cut.coverage
            if let fade = cut.fade {
                if style.fade == nil { style.fade = fade } else { left.insert("masks within masks (cut to their shapes, not their shades)") }
            }
        }
        if properties["filter"].map({ $0 != "none" }) ?? false { left.insert("filters") }
        if let blend = properties["mix-blend-mode"], blend != "normal" { left.insert("blend modes") }

        switch node.name {
        case "g", "a", "switch":
            try walkChildren(of: node, style: style, transform: transform)
        case "svg":
            // An image within the image: placed at its x and y, its viewBox
            // fitted to its width and height.
            let x = node.attributes["x"].flatMap(Self.length) ?? 0, y = node.attributes["y"].flatMap(Self.length) ?? 0
            var inner = CGAffineTransform(translationX: x, y: y)
            if let box = node.attributes["viewBox"].map(Self.numbers), box.count == 4, box[2] > 0, box[3] > 0,
               let w = node.attributes["width"].flatMap(Self.length), let h = node.attributes["height"].flatMap(Self.length) {
                inner = CGAffineTransform(translationX: -box[0], y: -box[1])
                    .concatenating(CGAffineTransform(scaleX: w / box[2], y: h / box[3]))
                    .concatenating(inner)
            }
            try walkChildren(of: node, style: style, transform: inner.concatenating(transform))
        case "use":
            guard let reference = node.attributes["href"], reference.hasPrefix("#"),
                  let target = ids[String(reference.dropFirst())],
                  useDepth < SVGReader.deepestUse, !using.contains(ObjectIdentifier(target))
            else { return }
            let x = node.attributes["x"].flatMap(Self.length) ?? 0, y = node.attributes["y"].flatMap(Self.length) ?? 0
            let placed = CGAffineTransform(translationX: x, y: y).concatenating(transform)
            useDepth += 1
            using.insert(ObjectIdentifier(target))
            defer {
                useDepth -= 1
                using.remove(ObjectIdentifier(target))
            }
            if target.name == "symbol" {
                try walkChildren(of: target, style: style, transform: placed)
            } else {
                try walk(target, inherited: style, transform: placed)
            }
        default:
            guard let path = Self.outline(of: node) else { return }
            add(path, style: style, transform: transform)
        }
    }

    /// What a `clip-path` or `mask` reference leaves, for an element whose
    /// transform to the canvas is `transform`: the area it shows, on the
    /// canvas, and how much of what is there shows, all of it alike
    /// (`coverage`) or, for a mask of one shape painted with a gradient,
    /// as that gradient's stops say (`fade`, its stops' alpha). A mask
    /// whose shapes show by different amounts is taken as all of them,
    /// showing fully, and named in what is left out. Nil, with what was
    /// left out named, when it can't be followed.
    private mutating func masking(
        _ value: String, transform: CGAffineTransform
    ) -> (area: CGPath, coverage: Double, fade: VectorGradient?)? {
        guard value.hasPrefix("url("), let close = value.firstIndex(of: ")") else { return nil }
        let reference = value[value.index(value.startIndex, offsetBy: 4)..<close].trimmingCharacters(in: CharacterSet(charactersIn: " '\"#"))
        guard let node = ids[reference], node.name == "clipPath" || node.name == "mask" else { return nil }
        let isMask = node.name == "mask"
        let units = node.attributes[isMask ? "maskContentUnits" : "clipPathUnits"]
        guard units == nil || units == "userSpaceOnUse" else {
            left.insert(isMask ? "masks by bounding box (drawn unmasked)" : "clipping paths by bounding box (drawn unclipped)")
            return nil
        }
        // A mask shows by its content's alpha, or by default its
        // luminance; a clip shows all of its shapes.
        let byAlpha = (declarations(of: node)["mask-type"] ?? node.attributes["mask-type"]) == "alpha"
        func coverage(_ color: [Double], _ opacity: Double) -> Double {
            let luminance = byAlpha ? 1 : 0.2126 * color[0] + 0.7152 * color[1] + 0.0722 * color[2]
            return luminance * color[3] * opacity
        }
        var placing = transform
        if let text = node.attributes["transform"] { placing = Self.transform(text).concatenating(transform) }
        var parts: [(area: CGPath, coverage: Double, fade: VectorGradient?)] = []
        // Its content inherits paint from it, as from a group.
        let inheritable: Set = ["fill", "fill-opacity", "fill-rule", "clip-rule", "color"]
        func gather(_ children: [SVGElement], _ placing: CGAffineTransform, inherited: [String: String], depth: Int) {
            for child in children {
                let properties = inherited.merging(declarations(of: child)) { _, own in own }
                if properties["display"] == "none" { continue }
                var t = placing
                if let text = child.attributes["transform"] { t = Self.transform(text).concatenating(placing) }
                if child.name == "g", depth < SVGReader.deepestUse {
                    gather(child.children, t, inherited: properties.filter { inheritable.contains($0.key) }, depth: depth + 1)
                    continue
                }
                var shape = child
                var shapeProperties = properties
                if child.name == "use", depth < SVGReader.deepestUse, let href = child.attributes["href"], href.hasPrefix("#"),
                   let target = ids[String(href.dropFirst())] {
                    let x = child.attributes["x"].flatMap(Self.length) ?? 0, y = child.attributes["y"].flatMap(Self.length) ?? 0
                    t = CGAffineTransform(translationX: x, y: y).concatenating(t)
                    if let text = target.attributes["transform"] { t = Self.transform(text).concatenating(t) }
                    shape = target
                    shapeProperties = properties.merging(declarations(of: target)) { _, own in own }
                }
                guard let elements = Self.outline(of: shape) else { continue }
                var shows = 1.0
                var fade: VectorGradient?
                if isMask {
                    let opacity = (shapeProperties["fill-opacity"].flatMap(Self.fraction) ?? 1)
                        * (shapeProperties["opacity"].flatMap(Self.fraction) ?? 1)
                    switch paint(shapeProperties["fill"] ?? "black", current: .color([0, 0, 0, 1])) {
                    case .none: shows = 0
                    case .color(let c): shows = coverage(c, opacity)
                    case .currentColor: shows = coverage(shapeProperties["color"].flatMap(Self.color) ?? [0, 0, 0, 1], opacity)
                    case .gradient(let g):
                        let box = VectorPath(elements).cgPath.boundingBoxOfPath
                        guard let made = gradient(g, box: box, transform: t, opacity: opacity) else { continue }
                        if var faded = made.gradient {
                            for i in faded.stops.indices { faded.stops[i].color = [1, 1, 1, coverage(faded.stops[i].color, 1)] }
                            fade = faded
                        } else {
                            shows = coverage(made.color, 1)
                        }
                    }
                    if shows <= 0 { continue }
                }
                var outline = VectorPath(elements).cgPath
                let rule = shapeProperties["clip-rule"] ?? shapeProperties["fill-rule"]
                if rule == "evenodd" { outline = outline.normalized(using: .evenOdd) }
                var toCanvas = t
                guard let placed = outline.copy(using: &toCanvas) else { continue }
                parts.append((placed, shows, fade))
            }
        }
        gather(node.children, placing, inherited: declarations(of: node).filter { inheritable.contains($0.key) }, depth: 0)
        // Nothing in it leaves nothing showing.
        guard let first = parts.first else { return (CGPath(rect: .zero, transform: nil), 1, nil) }
        if parts.count == 1 { return first }
        let area = parts.dropFirst().reduce(first.area) { $0.union($1.area) }
        if parts.contains(where: { $0.fade != nil || $0.coverage < 0.999 }) {
            left.insert("masks (cut to their shapes, not their shades)")
        }
        return (area, 1, nil)
    }

    private mutating func add(_ elements: [VectorPath.Element], style: Style, transform: CGAffineTransform) {
        guard style.visible, !elements.isEmpty else { return }
        let path = VectorPath(elements.map { Self.place($0, transform) })
        // The area a gradient in the element's own units is laid out on.
        let box = VectorPath(elements).cgPath.boundingBoxOfPath
        func color(_ paint: Paint, _ opacity: Double) -> (color: [Double], gradient: VectorGradient?)? {
            let base: [Double]
            switch paint {
            case .none: return nil
            case .color(let c): base = c
            case .currentColor: base = style.color
            case .gradient(let node):
                return gradient(node, box: box, transform: transform, opacity: opacity * style.groupOpacity)
            }
            let alpha = base[3] * opacity * style.groupOpacity
            return alpha > 0 ? ([base[0], base[1], base[2], min(1, alpha)], nil) : nil
        }
        let fill = color(style.fill, style.fillOpacity)
        var item = VectorArt.Item(path: path, fill: fill?.color, evenOdd: style.evenOdd, fillGradient: fill?.gradient)
        if let stroke = color(style.stroke, style.strokeOpacity), style.strokeWidth > 0 {
            let strokeColor = stroke.color
            item.strokeGradient = stroke.gradient
            // Widths and dashes are in the element's units: scaled by how
            // much its transform scales areas, to the canvas's.
            let scale = sqrt(abs(Double(transform.a * transform.d - transform.b * transform.c)))
            let dashes = style.dashes.count % 2 == 1 ? style.dashes + style.dashes : style.dashes
            item.stroke = VectorArt.Stroke(
                color: strokeColor, width: style.strokeWidth * scale, join: style.join, cap: style.cap,
                miterLimit: style.miterLimit, dashes: dashes.map { $0 * scale }, dashOffset: style.dashOffset * scale
            )
        }
        guard item.fill != nil || item.stroke != nil else { return }
        // What its masks show of it: its colors faded, or painted along
        // a mask's gradient in its own color.
        if style.coverage < 1 {
            func faded(_ color: [Double]) -> [Double] { [color[0], color[1], color[2], color[3] * style.coverage] }
            item.fill = item.fill.map(faded)
            if let color = item.stroke?.color { item.stroke?.color = faded(color) }
            for keyPath in [\VectorArt.Item.fillGradient, \VectorArt.Item.strokeGradient] {
                guard var gradient = item[keyPath: keyPath] else { continue }
                for i in gradient.stops.indices { gradient.stops[i].color = faded(gradient.stops[i].color) }
                item[keyPath: keyPath] = gradient
            }
        }
        if let fade = style.fade {
            func tinted(_ color: [Double]) -> VectorGradient {
                var gradient = fade
                for i in gradient.stops.indices { gradient.stops[i].color = [color[0], color[1], color[2], color[3] * fade.stops[i].color[3]] }
                return gradient
            }
            if let fill = item.fill {
                if item.fillGradient == nil { item.fillGradient = tinted(fill) } else { left.insert("masks over gradients (cut to their shapes, not their shades)") }
            }
            if let stroke = item.stroke {
                if item.strokeGradient == nil { item.strokeGradient = tinted(stroke.color) } else { left.insert("masks over gradients (cut to their shapes, not their shades)") }
            }
        }
        guard let clip = style.clip else {
            items.append(item)
            return
        }
        // Cut where it is now: its fill and stroke each become an area
        // filled with one color, which stretch with the drawing as they
        // would have.
        let outline = path.cgPath
        if let fill = item.fill {
            let area = (item.evenOdd ? outline.normalized(using: .evenOdd) : outline).intersection(clip)
            if !area.boundingBoxOfPath.isEmpty {
                items.append(VectorArt.Item(path: VectorPath(area), fill: fill, fillGradient: item.fillGradient))
            }
        }
        if let stroke = item.stroke {
            let area = stroke.area(along: outline).intersection(clip)
            if !area.boundingBoxOfPath.isEmpty {
                items.append(VectorArt.Item(path: VectorPath(area), fill: stroke.color, fillGradient: item.strokeGradient))
            }
        }
    }

    private static func place(_ element: VectorPath.Element, _ t: CGAffineTransform) -> VectorPath.Element {
        switch element {
        case .move(let p): .move(p.applying(t))
        case .line(let p): .line(p.applying(t))
        case .curve(let a, let b, let c): .curve(a.applying(t), b.applying(t), c.applying(t))
        case .close: .close
        }
    }

    // MARK: Styles

    /// An element's properties: its presentation attributes, then the
    /// `<style>` rules that match it, in order, then its `style`
    /// attribute, each over the last.
    private func declarations(of node: SVGElement) -> [String: String] {
        var result: [String: String] = [:]
        for name in Self.presentationAttributes {
            if let value = node.attributes[name] { result[name] = value.trimmingCharacters(in: .whitespaces) }
        }
        if !rules.isEmpty {
            let classes = Set((node.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
            let id = node.attributes["id"]
            func matches(_ selector: String) -> Bool {
                if selector == "*" { return true }
                if selector.hasPrefix("#") { return id == String(selector.dropFirst()) }
                let parts = selector.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
                if !parts[0].isEmpty, parts[0] != node.name { return false }
                return parts.dropFirst().allSatisfy { classes.contains($0) }
            }
            // Tags before classes before IDs, then in the order written.
            func weight(_ selector: String) -> Int {
                selector.hasPrefix("#") ? 2 : selector.contains(".") ? 1 : 0
            }
            for rule in rules.filter({ matches($0.selector) }).sorted(by: { (weight($0.selector), $0.order) < (weight($1.selector), $1.order) }) {
                for (name, value) in rule.declarations { result[name] = value }
            }
        }
        if let inline = node.attributes["style"] {
            for (name, value) in Self.declarations(inline) { result[name] = value }
        }
        return result
    }

    static let presentationAttributes = [
        "fill", "fill-opacity", "fill-rule", "stroke", "stroke-opacity", "stroke-width", "stroke-linejoin",
        "stroke-linecap", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "opacity", "color",
        "display", "visibility", "clip-path", "clip-rule", "mask", "filter", "mix-blend-mode", "stop-color", "stop-opacity", "mask-type",
    ]

    private mutating func apply(_ properties: [String: String], to style: inout Style) {
        if let value = properties["color"], let color = Self.color(value) { style.color = color }
        if let value = properties["fill"] { style.fill = paint(value, current: style.fill) }
        if let value = properties["stroke"] { style.stroke = paint(value, current: style.stroke) }
        if let value = properties["fill-opacity"].flatMap(Self.fraction) { style.fillOpacity = value }
        if let value = properties["stroke-opacity"].flatMap(Self.fraction) { style.strokeOpacity = value }
        if let value = properties["opacity"].flatMap(Self.fraction) { style.groupOpacity *= value }
        if let value = properties["fill-rule"] { style.evenOdd = value == "evenodd" }
        if let value = properties["stroke-width"].flatMap(Self.length), value >= 0 { style.strokeWidth = value }
        if let value = properties["stroke-linejoin"] {
            style.join = switch value {
            case "round": .round
            case "bevel": .bevel
            default: .miter
            }
        }
        if let value = properties["stroke-linecap"] {
            style.cap = switch value {
            case "round": .round
            case "square": .square
            default: .butt
            }
        }
        if let value = properties["stroke-miterlimit"].flatMap(Self.length), value >= 1 { style.miterLimit = value }
        if let value = properties["stroke-dasharray"] {
            let dashes = value == "none" ? [] : Self.numbers(value)
            style.dashes = dashes.allSatisfy { $0 >= 0 } ? dashes : []
        }
        if let value = properties["stroke-dashoffset"].flatMap(Self.length) { style.dashOffset = value }
        if let value = properties["visibility"] { style.visible = value != "hidden" && value != "collapse" }
    }

    private mutating func paint(_ value: String, current: Paint) -> Paint {
        let value = value.trimmingCharacters(in: .whitespaces)
        switch value.lowercased() {
        case "none", "transparent": return .none
        case "currentcolor": return .currentColor
        case "inherit": return current
        default: break
        }
        if value.hasPrefix("url(") {
            // A gradient, drawn as laid out; a pattern, drawn black; a
            // reference to nothing, the fallback written after it, or
            // else nothing.
            let close = value.firstIndex(of: ")") ?? value.endIndex
            let reference = value[value.index(value.startIndex, offsetBy: 4)..<close]
                .trimmingCharacters(in: CharacterSet(charactersIn: " '\"#"))
            let fallback = value[close...].dropFirst().trimmingCharacters(in: .whitespaces)
            switch ids[reference]?.name {
            case "linearGradient", "radialGradient": return .gradient(ids[reference]!)
            case "pattern":
                left.insert("patterns (drawn in one color)")
                return .color([0, 0, 0, 1])
            default:
                if fallback.isEmpty || fallback == "none" { return .none }
                return paint(fallback, current: current)
            }
        }
        if let color = Self.color(value) { return .color(color) }
        left.insert("colors it didn't recognize (drawn black)")
        return .color([0, 0, 0, 1])
    }

    /// A gradient's own attribute, or that of the gradient it takes it
    /// from (`href`), as far as eight deep.
    private func attribute(_ name: String, of gradient: SVGElement) -> String? {
        var node: SVGElement? = gradient
        for _ in 0..<8 {
            guard let current = node else { return nil }
            if let value = current.attributes[name] { return value }
            node = current.attributes["href"].flatMap { $0.hasPrefix("#") ? ids[String($0.dropFirst())] : nil }
        }
        return nil
    }

    /// A gradient's stops, its own or those of the gradient it takes them
    /// from, their places kept in order and their colors faded by
    /// `opacity`.
    private func stops(of gradient: SVGElement, opacity: Double) -> [PaintGradient.Stop] {
        var node: SVGElement? = gradient
        for _ in 0..<8 {
            guard let current = node else { return [] }
            let stops = current.children.filter { $0.name == "stop" }
            if !stops.isEmpty {
                var last = 0.0
                return stops.map { stop in
                    let properties = declarations(of: stop)
                    var color = properties["stop-color"].flatMap(Self.color) ?? [0, 0, 0, 1]
                    color[3] *= (properties["stop-opacity"].flatMap(Self.fraction) ?? 1) * opacity
                    last = max(last, stop.attributes["offset"].flatMap(Self.fraction) ?? 0)
                    return PaintGradient.Stop(color: color.map { min(1, max(0, $0)) }, location: last)
                }
            }
            node = current.attributes["href"].flatMap { $0.hasPrefix("#") ? ids[String($0.dropFirst())] : nil }
        }
        return []
    }

    /// A gradient laid out on `box` (the element's outline's bounds, in
    /// its own units) and moved to the canvas by `transform`: its first
    /// stop's color, which paints where the gradient can't, and the
    /// gradient on the canvas. Nil when it has no stops, which paints
    /// nothing.
    private mutating func gradient(
        _ node: SVGElement, box: CGRect, transform: CGAffineTransform, opacity: Double
    ) -> (color: [Double], gradient: VectorGradient?)? {
        let stops = stops(of: node, opacity: opacity)
        guard let first = stops.first, let last = stops.last else { return nil }
        // One stop, or a box with no area to lay one out on: its last
        // color throughout.
        let boxUnits = (attribute("gradientUnits", of: node) ?? "objectBoundingBox") != "userSpaceOnUse"
        guard stops.count > 1, !boxUnits || (box.width > 0 && box.height > 0) else { return (last.color, nil) }
        // Gradient space to the canvas: its own transform, then the box
        // it is laid out on, then the element's.
        var placing = attribute("gradientTransform", of: node).map(Self.transform) ?? .identity
        if boxUnits { placing = placing.concatenating(CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY)) }
        placing = placing.concatenating(transform)
        let diagonal = ((Double(size.width * size.width) + Double(size.height * size.height)) / 2).squareRoot()
        func coordinate(_ name: String, _ fallback: String, along reference: Double) -> Double {
            let text = (attribute(name, of: node) ?? fallback).trimmingCharacters(in: .whitespaces)
            if text.hasSuffix("%") { return (Double(text.dropLast()) ?? 0) / 100 * (boxUnits ? 1 : reference) }
            return Self.length(text) ?? 0
        }
        let spread: GradientRepeat = switch attribute("spreadMethod", of: node) {
        case "repeat": .repeats
        case "reflect": .reflect
        default: .hold
        }
        let w = Double(size.width), h = Double(size.height)
        if node.name == "radialGradient" {
            let cx = coordinate("cx", "50%", along: w), cy = coordinate("cy", "50%", along: h), r = coordinate("r", "50%", along: diagonal)
            guard r > 0 else { return (last.color, nil) }
            let fx = attribute("fx", of: node) == nil ? cx : coordinate("fx", "50%", along: w)
            let fy = attribute("fy", of: node) == nil ? cy : coordinate("fy", "50%", along: h)
            let linear = CGAffineTransform(a: placing.a, b: placing.b, c: placing.c, d: placing.d, tx: 0, ty: 0)
            return (first.color, VectorGradient(
                radial: true, start: CGPoint(x: cx, y: cy).applying(placing),
                axes: CGAffineTransform(scaleX: r, y: r).concatenating(linear),
                focal: CGPoint(x: fx, y: fy).applying(placing), spread: spread, stops: stops
            ))
        }
        let from = CGPoint(x: coordinate("x1", "0%", along: w), y: coordinate("y1", "0%", along: h))
        let to = CGPoint(x: coordinate("x2", "100%", along: w), y: coordinate("y2", "0%", along: h))
        guard let squared = VectorGradient.squared(from, to, through: placing) else { return (last.color, nil) }
        return (first.color, VectorGradient(radial: false, start: squared.start, end: squared.end, spread: spread, stops: stops))
    }

    static func declarations(_ text: String) -> [(String, String)] {
        text.split(separator: ";").compactMap { part in
            let pair = part.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else { return nil }
            let name = pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasSuffix("!important") { value = String(value.dropLast(10)).trimmingCharacters(in: .whitespaces) }
            return (name, value)
        }
    }

    /// The rules of a `<style>` sheet with simple selectors; others (with
    /// descendants, pseudo-classes, at-rules) are skipped.
    static func rules(in sheet: String, startingAt order: Int) -> [StyleRule] {
        var text = sheet
        while let open = text.range(of: "/*") {
            let close = text.range(of: "*/", range: open.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            text.removeSubrange(open.lowerBound..<close)
        }
        var result: [StyleRule] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            let selectors = rest[..<open]
            let body = String(rest[rest.index(after: open)..<close])
            rest = rest[rest.index(after: close)...]
            let declarations = Self.declarations(body)
            for selector in selectors.split(separator: ",") {
                let s = selector.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !s.isEmpty, !s.hasPrefix("@"), !s.contains(where: { " >+~:[".contains($0) }) else { continue }
                result.append(StyleRule(selector: s, declarations: declarations, order: order + result.count))
            }
        }
        return result
    }

    // MARK: Outlines

    /// The outline of a path or basic shape, in its own units.
    static func outline(of node: SVGElement) -> [VectorPath.Element]? {
        let a = node.attributes
        func number(_ name: String) -> Double { a[name].flatMap(length) ?? 0 }
        switch node.name {
        case "path":
            return a["d"].flatMap(pathElements)
        case "rect":
            let x = number("x"), y = number("y"), w = number("width"), h = number("height")
            guard w > 0, h > 0 else { return nil }
            var rx = a["rx"].flatMap(length), ry = a["ry"].flatMap(length)
            if rx == nil { rx = ry }
            if ry == nil { ry = rx }
            let cx = min(max(0, rx ?? 0), w / 2), cy = min(max(0, ry ?? 0), h / 2)
            guard cx > 0, cy > 0 else {
                return [.move(CGPoint(x: x, y: y)), .line(CGPoint(x: x + w, y: y)), .line(CGPoint(x: x + w, y: y + h)),
                        .line(CGPoint(x: x, y: y + h)), .close]
            }
            let k = 0.5522847498
            func p(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px, y: py) }
            return [
                .move(p(x + cx, y)), .line(p(x + w - cx, y)),
                .curve(p(x + w - cx + k * cx, y), p(x + w, y + cy - k * cy), p(x + w, y + cy)),
                .line(p(x + w, y + h - cy)),
                .curve(p(x + w, y + h - cy + k * cy), p(x + w - cx + k * cx, y + h), p(x + w - cx, y + h)),
                .line(p(x + cx, y + h)),
                .curve(p(x + cx - k * cx, y + h), p(x, y + h - cy + k * cy), p(x, y + h - cy)),
                .line(p(x, y + cy)),
                .curve(p(x, y + cy - k * cy), p(x + cx - k * cx, y), p(x + cx, y)),
                .close,
            ]
        case "circle", "ellipse":
            let cx = number("cx"), cy = number("cy")
            let rx = node.name == "circle" ? number("r") : number("rx")
            let ry = node.name == "circle" ? number("r") : number("ry")
            guard rx > 0, ry > 0 else { return nil }
            return ellipse(center: CGPoint(x: cx, y: cy), rx: rx, ry: ry)
        case "line":
            return [.move(CGPoint(x: number("x1"), y: number("y1"))), .line(CGPoint(x: number("x2"), y: number("y2")))]
        case "polyline", "polygon":
            let values = numbers(a["points"] ?? "")
            guard values.count >= 4 else { return nil }
            var elements: [VectorPath.Element] = [.move(CGPoint(x: values[0], y: values[1]))]
            for i in stride(from: 2, to: values.count - 1, by: 2) { elements.append(.line(CGPoint(x: values[i], y: values[i + 1]))) }
            if node.name == "polygon" { elements.append(.close) }
            return elements
        default:
            return nil
        }
    }

    static func ellipse(center c: CGPoint, rx: Double, ry: Double) -> [VectorPath.Element] {
        let k = 0.5522847498
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: Double(c.x) + x, y: Double(c.y) + y) }
        return [
            .move(p(rx, 0)),
            .curve(p(rx, k * ry), p(k * rx, ry), p(0, ry)),
            .curve(p(-k * rx, ry), p(-rx, k * ry), p(-rx, 0)),
            .curve(p(-rx, -k * ry), p(-k * rx, -ry), p(0, -ry)),
            .curve(p(k * rx, -ry), p(rx, -k * ry), p(rx, 0)),
            .close,
        ]
    }

    /// SVG path data as moves, lines, cubics and closes, absolute. What
    /// reads before an error is kept, as SVG says.
    static func pathElements(_ data: String) -> [VectorPath.Element]? {
        var scanner = PathNumbers(data)
        var elements: [VectorPath.Element] = []
        var current = CGPoint.zero, start = CGPoint.zero
        // The last curve's second control point, for S and T to reflect.
        var lastCubic: CGPoint?, lastQuad: CGPoint?
        var command: Character?
        reading: while true {
            if let next = scanner.command() {
                command = next
            } else if command == nil || !scanner.hasNumber() {
                break
            } else if command == "M" {
                command = "L"
            } else if command == "m" {
                command = "l"
            }
            guard let c = command else { break }
            let relative = c.isLowercase
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return relative ? CGPoint(x: Double(current.x) + x, y: Double(current.y) + y) : CGPoint(x: x, y: y)
            }
            var cubic: CGPoint?, quad: CGPoint?
            switch c.uppercased() {
            case "M":
                guard let p = point() else { break reading }
                elements.append(.move(p))
                current = p
                start = p
            case "L":
                guard let p = point() else { break reading }
                elements.append(.line(p))
                current = p
            case "H":
                guard let x = scanner.number() else { break reading }
                current = CGPoint(x: relative ? Double(current.x) + x : x, y: Double(current.y))
                elements.append(.line(current))
            case "V":
                guard let y = scanner.number() else { break reading }
                current = CGPoint(x: Double(current.x), y: relative ? Double(current.y) + y : y)
                elements.append(.line(current))
            case "C":
                guard let a = point(), let b = point(), let p = point() else { break reading }
                elements.append(.curve(a, b, p))
                cubic = b
                current = p
            case "S":
                let a = lastCubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                guard let b = point(), let p = point() else { break reading }
                elements.append(.curve(a, b, p))
                cubic = b
                current = p
            case "Q":
                guard let q = point(), let p = point() else { break reading }
                elements.append(quadratic(from: current, q, p))
                quad = q
                current = p
            case "T":
                let q = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                guard let p = point() else { break reading }
                elements.append(quadratic(from: current, q, p))
                quad = q
                current = p
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(), let angle = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = point() else { break reading }
                elements += arc(from: current, to: p, rx: abs(rx), ry: abs(ry), angle: angle, large: large, sweep: sweep)
                current = p
            case "Z":
                elements.append(.close)
                current = start
                // A close takes no numbers: what follows needs a command.
                command = nil
            default:
                break reading
            }
            lastCubic = cubic
            lastQuad = quad
        }
        return elements.isEmpty ? nil : elements
    }

    static func quadratic(from p0: CGPoint, _ q: CGPoint, _ p: CGPoint) -> VectorPath.Element {
        .curve(
            CGPoint(x: p0.x + 2 / 3 * (q.x - p0.x), y: p0.y + 2 / 3 * (q.y - p0.y)),
            CGPoint(x: p.x + 2 / 3 * (q.x - p.x), y: p.y + 2 / 3 * (q.y - p.y)),
            p
        )
    }

    /// An elliptical arc as cubic curves, each at most a quarter turn
    /// (SVG 1.1, appendix F.6).
    static func arc(from p0: CGPoint, to p1: CGPoint, rx: Double, ry: Double, angle: Double, large: Bool, sweep: Bool) -> [VectorPath.Element] {
        guard p0 != p1 else { return [] }
        guard rx > 0, ry > 0 else { return [.line(p1)] }
        let phi = angle * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = Double(p0.x - p1.x) / 2, dy = Double(p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        var rx = rx, ry = ry
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = denominator > 0 ? (max(0, numerator) / denominator).squareRoot() : 0
        if large == sweep { factor = -factor }
        let cxp = factor * rx * y1 / ry, cyp = -factor * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + Double(p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + Double(p0.y + p1.y) / 2
        func angleBetween(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta1 = angleBetween(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angleBetween((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let pieces = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(pieces)
        let k = 4.0 / 3.0 * tan(step / 4)
        func point(_ t: Double) -> (CGPoint, CGVector) {
            let x = rx * cos(t), y = ry * sin(t)
            let tx = -rx * sin(t), ty = ry * cos(t)
            return (
                CGPoint(x: cx + cosPhi * x - sinPhi * y, y: cy + sinPhi * x + cosPhi * y),
                CGVector(dx: cosPhi * tx - sinPhi * ty, dy: sinPhi * tx + cosPhi * ty)
            )
        }
        var elements: [VectorPath.Element] = []
        var t = theta1
        for index in 0..<pieces {
            let (a, da) = point(t)
            let (b, db) = point(t + step)
            let end = index == pieces - 1 ? p1 : b
            elements.append(.curve(
                CGPoint(x: a.x + k * da.dx, y: a.y + k * da.dy),
                CGPoint(x: b.x - k * db.dx, y: b.y - k * db.dy),
                end
            ))
            t += step
        }
        return elements
    }

    // MARK: Values

    static func numbers(_ text: String) -> [Double] {
        var scanner = PathNumbers(text)
        var result: [Double] = []
        while let value = scanner.number() { result.append(value) }
        return result
    }

    /// A length in user units: a number, with px, pt, pc, mm, cm or in.
    /// Percentages and font-relative units aren't known here, so nil.
    static func length(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        let units: [(String, Double)] = [("px", 1), ("pt", 4.0 / 3), ("pc", 16), ("mm", 96 / 25.4), ("cm", 96 / 2.54), ("in", 96)]
        for (unit, factor) in units where text.hasSuffix(unit) {
            return Double(text.dropLast(unit.count)).flatMap { $0.isFinite ? $0 * factor : nil }
        }
        return Double(text).flatMap { $0.isFinite ? $0 : nil }
    }

    /// A number from 0 to 1, or a percentage.
    static func fraction(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let value = text.hasSuffix("%") ? Double(text.dropLast()).map { $0 / 100 } : Double(text)
        return value.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
    }

    static func transform(_ text: String) -> CGAffineTransform {
        var result = CGAffineTransform.identity
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let name = rest[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\n\r"))
            let v = numbers(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
            var t = CGAffineTransform.identity
            switch name {
            case "matrix" where v.count == 6: t = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            case "translate" where !v.isEmpty: t = CGAffineTransform(translationX: v[0], y: v.count > 1 ? v[1] : 0)
            case "scale" where !v.isEmpty: t = CGAffineTransform(scaleX: v[0], y: v.count > 1 ? v[1] : v[0])
            case "rotate" where !v.isEmpty:
                let r = v[0] * .pi / 180
                t = v.count >= 3
                    ? CGAffineTransform(translationX: -v[1], y: -v[2]).concatenating(CGAffineTransform(rotationAngle: r))
                        .concatenating(CGAffineTransform(translationX: v[1], y: v[2]))
                    : CGAffineTransform(rotationAngle: r)
            case "skewX" where !v.isEmpty: t = CGAffineTransform(a: 1, b: 0, c: tan(v[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY" where !v.isEmpty: t = CGAffineTransform(a: 1, b: tan(v[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default: continue
            }
            // Written left to right, applied right to left: each later one
            // acts on the point first.
            result = t.concatenating(result)
        }
        return result
    }

    /// A CSS color: hex, rgb(), rgba(), hsl(), hsla() or a name. Nil for
    /// anything else.
    static func color(_ text: String) -> [Double]? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            let hex = Array(text.dropFirst())
            func digit(_ c: Character) -> Double? { c.hexDigitValue.map(Double.init) }
            let values = hex.compactMap(digit)
            guard values.count == hex.count else { return nil }
            switch values.count {
            case 3, 4:
                let c = values.map { $0 * 17 / 255 }
                return [c[0], c[1], c[2], c.count == 4 ? c[3] : 1]
            case 6, 8:
                let c = stride(from: 0, to: values.count, by: 2).map { (values[$0] * 16 + values[$0 + 1]) / 255 }
                return [c[0], c[1], c[2], c.count == 4 ? c[3] : 1]
            default:
                return nil
            }
        }
        if let open = text.firstIndex(of: "("), text.hasSuffix(")") {
            let name = text[..<open]
            let parts = text[text.index(after: open)..<text.index(before: text.endIndex)]
                .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init)
            func channel(_ part: String) -> Double? {
                part.hasSuffix("%") ? Double(part.dropLast()).map { $0 / 100 } : Double(part).map { $0 / 255 }
            }
            let alpha = parts.count > 3 ? fraction(parts[3]) ?? 1 : 1
            switch name {
            case "rgb", "rgba":
                guard parts.count >= 3 else { return nil }
                let c = parts.prefix(3).compactMap(channel)
                guard c.count == 3 else { return nil }
                return c.map { min(1, max(0, $0)) } + [alpha]
            case "hsl", "hsla":
                guard parts.count >= 3, let h = Double(parts[0].replacingOccurrences(of: "deg", with: "")),
                      let s = fraction(parts[1]), let l = fraction(parts[2]) else { return nil }
                let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
                func f(_ n: Double) -> Double {
                    let k = (n + hue * 12).truncatingRemainder(dividingBy: 12)
                    return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
                }
                return [f(0), f(8), f(4), alpha]
            default:
                return nil
            }
        }
        guard let hex = namedColors[text] else { return nil }
        return [Double((hex >> 16) & 0xff) / 255, Double((hex >> 8) & 0xff) / 255, Double(hex & 0xff) / 255, 1]
    }

    /// CSS's named colors.
    static let namedColors: [String: Int] = [
        "aliceblue": 0xf0f8ff, "antiquewhite": 0xfaebd7, "aqua": 0x00ffff, "aquamarine": 0x7fffd4, "azure": 0xf0ffff,
        "beige": 0xf5f5dc, "bisque": 0xffe4c4, "black": 0x000000, "blanchedalmond": 0xffebcd, "blue": 0x0000ff,
        "blueviolet": 0x8a2be2, "brown": 0xa52a2a, "burlywood": 0xdeb887, "cadetblue": 0x5f9ea0, "chartreuse": 0x7fff00,
        "chocolate": 0xd2691e, "coral": 0xff7f50, "cornflowerblue": 0x6495ed, "cornsilk": 0xfff8dc, "crimson": 0xdc143c,
        "cyan": 0x00ffff, "darkblue": 0x00008b, "darkcyan": 0x008b8b, "darkgoldenrod": 0xb8860b, "darkgray": 0xa9a9a9,
        "darkgreen": 0x006400, "darkgrey": 0xa9a9a9, "darkkhaki": 0xbdb76b, "darkmagenta": 0x8b008b,
        "darkolivegreen": 0x556b2f, "darkorange": 0xff8c00, "darkorchid": 0x9932cc, "darkred": 0x8b0000,
        "darksalmon": 0xe9967a, "darkseagreen": 0x8fbc8f, "darkslateblue": 0x483d8b, "darkslategray": 0x2f4f4f,
        "darkslategrey": 0x2f4f4f, "darkturquoise": 0x00ced1, "darkviolet": 0x9400d3, "deeppink": 0xff1493,
        "deepskyblue": 0x00bfff, "dimgray": 0x696969, "dimgrey": 0x696969, "dodgerblue": 0x1e90ff,
        "firebrick": 0xb22222, "floralwhite": 0xfffaf0, "forestgreen": 0x228b22, "fuchsia": 0xff00ff,
        "gainsboro": 0xdcdcdc, "ghostwhite": 0xf8f8ff, "gold": 0xffd700, "goldenrod": 0xdaa520, "gray": 0x808080,
        "green": 0x008000, "greenyellow": 0xadff2f, "grey": 0x808080, "honeydew": 0xf0fff0, "hotpink": 0xff69b4,
        "indianred": 0xcd5c5c, "indigo": 0x4b0082, "ivory": 0xfffff0, "khaki": 0xf0e68c, "lavender": 0xe6e6fa,
        "lavenderblush": 0xfff0f5, "lawngreen": 0x7cfc00, "lemonchiffon": 0xfffacd, "lightblue": 0xadd8e6,
        "lightcoral": 0xf08080, "lightcyan": 0xe0ffff, "lightgoldenrodyellow": 0xfafad2, "lightgray": 0xd3d3d3,
        "lightgreen": 0x90ee90, "lightgrey": 0xd3d3d3, "lightpink": 0xffb6c1, "lightsalmon": 0xffa07a,
        "lightseagreen": 0x20b2aa, "lightskyblue": 0x87cefa, "lightslategray": 0x778899, "lightslategrey": 0x778899,
        "lightsteelblue": 0xb0c4de, "lightyellow": 0xffffe0, "lime": 0x00ff00, "limegreen": 0x32cd32,
        "linen": 0xfaf0e6, "magenta": 0xff00ff, "maroon": 0x800000, "mediumaquamarine": 0x66cdaa,
        "mediumblue": 0x0000cd, "mediumorchid": 0xba55d3, "mediumpurple": 0x9370db, "mediumseagreen": 0x3cb371,
        "mediumslateblue": 0x7b68ee, "mediumspringgreen": 0x00fa9a, "mediumturquoise": 0x48d1cc,
        "mediumvioletred": 0xc71585, "midnightblue": 0x191970, "mintcream": 0xf5fffa, "mistyrose": 0xffe4e1,
        "moccasin": 0xffe4b5, "navajowhite": 0xffdead, "navy": 0x000080, "oldlace": 0xfdf5e6, "olive": 0x808000,
        "olivedrab": 0x6b8e23, "orange": 0xffa500, "orangered": 0xff4500, "orchid": 0xda70d6,
        "palegoldenrod": 0xeee8aa, "palegreen": 0x98fb98, "paleturquoise": 0xafeeee, "palevioletred": 0xdb7093,
        "papayawhip": 0xffefd5, "peachpuff": 0xffdab9, "peru": 0xcd853f, "pink": 0xffc0cb, "plum": 0xdda0dd,
        "powderblue": 0xb0e0e6, "purple": 0x800080, "rebeccapurple": 0x663399, "red": 0xff0000,
        "rosybrown": 0xbc8f8f, "royalblue": 0x4169e1, "saddlebrown": 0x8b4513, "salmon": 0xfa8072,
        "sandybrown": 0xf4a460, "seagreen": 0x2e8b57, "seashell": 0xfff5ee, "sienna": 0xa0522d, "silver": 0xc0c0c0,
        "skyblue": 0x87ceeb, "slateblue": 0x6a5acd, "slategray": 0x708090, "slategrey": 0x708090, "snow": 0xfffafa,
        "springgreen": 0x00ff7f, "steelblue": 0x4682b4, "tan": 0xd2b48c, "teal": 0x008080, "thistle": 0xd8bfd8,
        "tomato": 0xff6347, "turquoise": 0x40e0d0, "violet": 0xee82ee, "wheat": 0xf5deb3, "white": 0xffffff,
        "whitesmoke": 0xf5f5f5, "yellow": 0xffff00, "yellowgreen": 0x9acd32,
    ]
}
