import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Reading SVG files into drawings (docs/graphic-layers.md, "SVG").
@Suite struct SVGReaderTests {
    private func read(_ body: String, viewBox: String = "0 0 100 50") throws -> VectorArt {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" viewBox=\"\(viewBox)\">\(body)</svg>"
        return try SVGReader.read(Data(svg.utf8), name: "test")
    }

    private func bounds(_ item: VectorArt.Item) -> CGRect { item.path.cgPath.boundingBoxOfPath }

    private func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 0.01) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    @Test func theCanvasIsTheViewBoxAndShapesAreItsAreas() throws {
        let art = try read(#"""
            <rect x="10" y="5" width="30" height="20" fill="#ff0000"/>
            <circle cx="70" cy="25" r="10" fill="blue"/>
            <ellipse cx="50" cy="40" rx="8" ry="4"/>
            <polygon points="0,0 10,0 5,8" fill="rgb(0, 128, 0)"/>
            """#, viewBox: "-10 -10 100 50")
        #expect(art.size == CGSize(width: 100, height: 50))
        #expect(art.items.count == 4)
        // Moved by the viewBox's origin onto a canvas starting at 0, 0.
        #expect(near(bounds(art.items[0]), CGRect(x: 20, y: 15, width: 30, height: 20)))
        #expect(near(bounds(art.items[1]), CGRect(x: 70, y: 25, width: 20, height: 20)))
        #expect(art.items[0].fill == [1, 0, 0, 1])
        #expect(art.items[1].fill == [0, 0, 1, 1])
        // Black is the fill no one set.
        #expect(art.items[2].fill == [0, 0, 0, 1])
        #expect(art.items[3].fill.map { abs($0[1] - 128.0 / 255) < 1e-9 } == true)
    }

    @Test func pathDataReadsEveryCommandAndCompactNumbers() throws {
        // Relative moves with implied lines after them, numbers run
        // together, H and V, smooth cubics and quadratics, and arcs with
        // their flags packed.
        let art = try read(#"""
            <path d="m10 10 20 0 0 10h-20z"/>
            <path d="M0-5.5.5 1e1 2"/>
            <path d="M0 0C10 0 10 10 20 10S30 20 40 20Q50 0 60 20T80 20"/>
            <path d="M10 30a10 10 0 1020 0"/>
            """#)
        #expect(art.items.count == 4)
        #expect(near(bounds(art.items[0]), CGRect(x: 10, y: 10, width: 20, height: 10)))
        let packed = art.items[1].path.elements
        // A number missing its pair ends the path, keeping what came before.
        #expect(packed == [.move(CGPoint(x: 0, y: -5.5)), .line(CGPoint(x: 0.5, y: 10))])
        let curves = art.items[2].path.elements.filter { if case .curve = $0 { true } else { false } }
        #expect(curves.count == 4)
        // A half circle of radius 10 below the line from (10, 30) to
        // (30, 30), the sweep flag set: down to y = 40.
        let arc = bounds(art.items[3])
        #expect(abs(arc.minX - 10) < 0.01 && abs(arc.maxX - 30) < 0.01)
        #expect(abs(arc.maxY - 40) < 0.05 && abs(arc.minY - 30) < 0.01)
    }

    @Test func groupsPassOnStyleAndTransforms() throws {
        let art = try read(#"""
            <g fill="#00ff00" stroke="black" stroke-width="2" opacity="0.5" transform="translate(10 5)">
              <g transform="scale(2)">
                <rect width="10" height="5" fill-opacity="0.5"/>
                <rect width="10" height="5" stroke="none" style="fill: #ff0000"/>
              </g>
              <rect transform="rotate(90)" width="10" height="2"/>
            </g>
            """#)
        #expect(art.items.count == 3)
        #expect(near(bounds(art.items[0]), CGRect(x: 10, y: 5, width: 20, height: 10)))
        // Fill, its opacity and the group's opacity, multiplied.
        #expect(art.items[0].fill == [0, 1, 0, 0.25])
        // The stroke's width follows the scale.
        #expect(art.items[0].stroke?.width == 4)
        #expect(art.items[0].stroke?.color == [0, 0, 0, 0.5])
        // A style attribute is over the inherited fill; stroke none drops it.
        #expect(art.items[1].fill == [1, 0, 0, 0.5])
        #expect(art.items[1].stroke == nil)
        // Turned a quarter about the group's origin: from x = 8 to 10.
        #expect(near(bounds(art.items[2]), CGRect(x: 8, y: 5, width: 2, height: 10)))
    }

    @Test func styleSheetsUseAndHiddenElementsAreFollowed() throws {
        let art = try read(#"""
            <style>/* Illustrator writes classes */ .a, .b { fill: #0000ff } #special { fill: red } rect.a { stroke: white } a:hover { fill: lime }</style>
            <defs><path id="dot" d="M0 0h4v4h-4z"/><symbol id="sym"><rect width="2" height="2"/></symbol></defs>
            <rect class="a" width="5" height="5"/>
            <rect class="a" id="special" width="5" height="5"/>
            <use xlink:href="#dot" x="20" y="10"/>
            <use href="#sym" x="40"/>
            <rect width="5" height="5" display="none"/>
            <rect width="5" height="5" visibility="hidden"/>
            """#)
        #expect(art.items.count == 4)
        #expect(art.items[0].fill == [0, 0, 1, 1])
        #expect(art.items[0].stroke?.color == [1, 1, 1, 1])
        // An ID's rule is over a class's.
        #expect(art.items[1].fill == [1, 0, 0, 1])
        #expect(near(bounds(art.items[2]), CGRect(x: 20, y: 10, width: 4, height: 4)))
        #expect(near(bounds(art.items[3]), CGRect(x: 40, y: 0, width: 2, height: 2)))
    }

    @Test func whatIsntDrawnIsNamed() throws {
        let art = try read(#"""
            <rect width="10" height="10" fill="url(#nowhere) #00ff00"/>
            <rect width="10" height="10" fill="url(#nowhere)"/>
            <text x="0" y="10">Hello</text>
            <image href="x.png" width="10" height="10"/>
            <rect width="10" height="10" clip-path="url(#nowhere)" fill="papayawhipp"/>
            """#)
        #expect(art.items.count == 2)
        // A fallback after the reference is taken as written; a reference
        // to nothing paints nothing.
        #expect(art.items[0].fill == [0, 1, 0, 1])
        // A clip that isn't there doesn't clip, and an unknown color is
        // drawn black.
        #expect(art.items[1].fill == [0, 0, 0, 1])
        #expect(art.leftOut == ["colors it didn't recognize (drawn black)", "embedded images", "text"])
    }

    @Test func gradientsArePlacedOnTheCanvas() throws {
        let art = try read(#"""
            <defs>
              <linearGradient id="across"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff" stop-opacity="0.5"/></linearGradient>
              <linearGradient id="down" href="#across" x1="0" y1="0" x2="0" y2="1" spreadMethod="reflect"/>
              <radialGradient id="round" gradientUnits="userSpaceOnUse" cx="50" cy="25" r="10" gradientTransform="translate(50 25) scale(2 1) translate(-50 -25)">
                <stop offset="0.2" stop-color="white"/><stop offset="0.1" stop-color="black"/>
              </radialGradient>
            </defs>
            <rect x="10" y="10" width="40" height="20" fill="url(#across)"/>
            <rect x="10" y="10" width="40" height="20" transform="translate(5 0)" fill="url(#down)"/>
            <rect width="100" height="50" fill="url(#round)"/>
            """#)
        #expect(art.items.count == 3)
        // Across its bounds, by default; its color where it can't paint is
        // its first stop's.
        let across = try #require(art.items[0].fillGradient)
        #expect(art.items[0].fill == [1, 0, 0, 1])
        #expect(across.radial == false)
        #expect(across.start == CGPoint(x: 10, y: 10))
        #expect(abs(across.end.x - 50) < 1e-9 && across.end.y == 10)
        #expect(across.stops.map(\.color) == [[1, 0, 0, 1], [0, 0, 1, 0.5]])
        // Its stops and layout taken from the gradient it names, its own
        // points moved with the element.
        let down = try #require(art.items[1].fillGradient)
        #expect(down.start == CGPoint(x: 15, y: 10))
        #expect(down.end.x == 15 && abs(down.end.y - 30) < 1e-9)
        #expect(down.spread == .reflect)
        // An ellipse twice as wide as it is tall, about the middle; a stop
        // before the one ahead of it is moved up to it.
        let round = try #require(art.items[2].fillGradient)
        #expect(round.radial)
        #expect(round.start == CGPoint(x: 50, y: 25))
        #expect(round.focal == CGPoint(x: 50, y: 25))
        #expect(round.axes.a == 20)
        #expect(round.axes.d == 10)
        #expect(round.stops.map(\.location) == [0.2, 0.2])
        // Placed into a frame, a linear one's stops land where they did on
        // the canvas.
        let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        let bounds = CGRect(x: 20, y: 20, width: 80, height: 40)
        let placed = try #require(across.paint(art.transform(into: frame), on: bounds))
        #expect(placed.fill.gradient.start == CGPoint(x: 0, y: 0))
        #expect(abs(placed.fill.gradient.end.x - 1) < 1e-9)
        #expect(art.leftOut.isEmpty)
    }

    @Test func clipsAndMasksCutWhatTheyHold() throws {
        let art = try read(#"""
            <defs>
              <clipPath id="left"><rect width="50" height="50"/></clipPath>
              <mask id="half" fill="white"><rect x="10" width="10" height="50" fill-opacity="0.5"/></mask>
              <mask id="fade" style="mask-type:alpha"><rect width="100" height="50" fill="url(#out)"/></mask>
              <linearGradient id="out"><stop offset="0"/><stop offset="1" stop-opacity="0"/></linearGradient>
            </defs>
            <g clip-path="url(#left)"><rect x="25" width="50" height="10" fill="red"/></g>
            <rect width="100" height="50" fill="#00ff00" mask="url(#half)"/>
            <rect width="100" height="50" fill="#0000ff" mask="url(#fade)"/>
            """#)
        #expect(art.items.count == 3)
        // A clip leaves only what lies inside it.
        #expect(near(bounds(art.items[0]), CGRect(x: 25, y: 0, width: 25, height: 10)))
        // A mask of one shade cuts to its shapes and shows that much,
        // its paint inherited from the mask.
        #expect(near(bounds(art.items[1]), CGRect(x: 10, y: 0, width: 10, height: 50)))
        #expect(art.items[1].fill == [0, 1, 0, 0.5])
        // A mask of a gradient paints its color along it, by alpha here.
        let fade = try #require(art.items[2].fillGradient)
        #expect(fade.stops.map { $0.color[2] } == [1, 1])
        #expect(fade.stops.map { $0.color[3] } == [1, 0])
        #expect(art.leftOut.isEmpty)
    }

    @Test func theRootElementsStyleIsInherited() throws {
        let art = try SVGReader.read(Data(#"""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10" fill="none" stroke="#ff0000">
              <rect width="10" height="10"/>
            </svg>
            """#.utf8), name: "root")
        #expect(art.items.count == 1)
        #expect(art.items[0].fill == nil)
        #expect(art.items[0].stroke?.color == [1, 0, 0, 1])
    }

    @Test func filesThatArentDrawingsAreRefused() throws {
        #expect(throws: SVGReader.Failure.unreadable) { try SVGReader.read(Data("<svg><rect".utf8), name: "x") }
        #expect(throws: SVGReader.Failure.notSVG) { try SVGReader.read(Data("<html/>".utf8), name: "x") }
        #expect(throws: SVGReader.Failure.empty) { try read("<text>Only words</text>") }
        #expect(throws: SVGReader.Failure.empty) { try read(#"<rect width="0" height="5"/><path d="Q"/>"#) }
        // A `<use>` of itself, or two of each other, draws what it can and
        // ends.
        let looped = try read(#"""
            <g id="a"><rect width="1" height="1"/><use href="#b"/></g>
            <g id="b"><use href="#a"/></g>
            """#)
        #expect(looped.items.count < 10)
    }

    @Test func outlinesAreSavedAsPathDataAndReadBack() throws {
        let path = VectorPath([
            .move(CGPoint(x: 1.5, y: -2)), .line(CGPoint(x: 10, y: 0.125)),
            .curve(CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4), CGPoint(x: 5, y: 6)), .close,
        ])
        #expect(path.text == "M1.5 -2L10 0.125C1 2 3 4 5 6Z")
        #expect(VectorPath(text: path.text) == path)
        #expect(VectorPath(text: "M0 0Q1 1 2 2") == nil)
        #expect(VectorPath(text: "M0 0L1") == nil)
    }

    @Test func anSVGEffectIsSavedWithItsDrawing() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-svg-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let art = try read(#"""
            <defs>
              <radialGradient id="r" fx="0.3" gradientTransform="rotate(30)"><stop stop-color="#f00"/><stop offset="1" stop-color="#00f" stop-opacity="0.25"/></radialGradient>
              <linearGradient id="l" spreadMethod="reflect" x2="0.5"><stop stop-color="#0f0"/><stop offset="1" stop-color="#fff"/></linearGradient>
            </defs>
            <path d="M0 0h50v50h-50zM10 10v30h30v-30z" fill-rule="evenodd" fill="#336699" stroke="#fff" stroke-width="3" stroke-dasharray="4 2" stroke-linejoin="round"/>
            <rect x="60" width="30" height="20" fill="url(#r)" stroke="url(#l)"/>
            """#)
        // Its gradients are kept, placed, as they were read.
        #expect(art.items[1].fillGradient?.radial == true)
        #expect(art.items[1].strokeGradient?.spread == .reflect)
        var project = EditingProject.empty
        let made = project.addVectorLayer(art, to: project.rootTimelineID)
        let placed = try #require(made)
        let package = root.appending(path: "Drawing.amv", directoryHint: .isDirectory)
        try await ProjectStore.save(project, to: package)
        let loaded = try await ProjectStore.load(from: package, importMedia: { _ in throw CocoaError(.fileNoSuchFile) })
        let clip = try #require(loaded.project.timeline(id: project.rootTimelineID)?.layers.first?.clips.first { $0.id == placed.clipID })
        let effect = try #require(clip.effects.first)
        #expect(effect.kind == .svg)
        #expect(effect.vector == art)
        #expect(effect.vector?.fingerprint == art.fingerprint)
    }

    @Test func aDrawingIsFittedToTheFrameOnALayerOfItsOwn() throws {
        let art = try read(#"<rect width="100" height="50"/>"#)
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 1920, height: 1080)
        let made = project.addVectorLayer(art, to: project.rootTimelineID, from: CMTime(seconds: 2, preferredTimescale: 600))
        let placed = try #require(made)
        let clip = try #require(project.timelines[0].layers.first?.clips.first)
        #expect(clip.id == placed.clipID)
        #expect(clip.source == .graphic)
        #expect(clip.startOffset == CMTime(seconds: 2, preferredTimescale: 600))
        // As wide as the frame, its aspect kept: 1920 by 960.
        #expect(clip.effects.first?.control(.shapeSize)?.number.value.values == [1920, 960])
        // It can't be made from nothing.
        #expect(!EffectKind.generators.contains(.svg))
        #expect(project.addShapeLayer(.svg, to: project.rootTimelineID) == nil)
    }
}
