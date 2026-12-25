import CoreGraphics
import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// What the Waveform Designer does to a clip (docs/waveform-designer.md).
@Suite struct WaveformDesignTests {
    private func values(_ effect: Effect, _ kind: ControlKind) -> [Double]? { effect.control(kind)?.values(at: .zero) }

    @Test func aStyleLeavesTheWaveformWhereItIs() throws {
        var wave = Effect(kind: .waveform)
        wave.name = "Drums"
        wave.listensTo = .layer(UUID())
        wave.changeControl(.waveStart) { $0.number = AnimatedValue(ComponentValue(values: [-300, 200])) }
        wave.changeControl(.waveHeight) { $0.number = AnimatedValue(ComponentValue(values: [77])) }
        let before = wave
        let style = try #require(LookRecipes.waveformStyles.first { $0.0 == "Peak Bars" }?.1.first)
        wave.takeWaveformStyle(style)
        #expect(wave.id == before.id && wave.name == "Drums" && wave.listensTo == before.listensTo)
        #expect(wave.controls.map(\.id) == before.controls.map(\.id))
        #expect(values(wave, .waveStart) == [-300, 200] && values(wave, .waveHeight) == [77])
        #expect(values(wave, .wavePeakHold) == [700])
        #expect(WaveformGraph.current(of: wave) == .bars)
    }

    // MARK: The tiles

    /// Every graph's and style's tile has something drawn, none of it off
    /// the tile, from the sound the designer hears.
    @Test func everyTileIsDrawnFromTheSound() throws {
        let sound = try #require(try WaveformFixture(music: true).sound)
        let moment = WaveformListening.Moment(sound: sound, time: 5.5)
        let clock = ContinuousClock(), all = CGRect(origin: .zero, size: WaveformPreview.frame)
        var took: [(name: String, time: Duration)] = []
        func check(_ name: String, _ make: () -> WaveformPreview.Picture) {
            let start = clock.now, picture = make()
            took.append((name, clock.now - start))
            let shown = picture.paints.filter { $0.gradient != nil || ($0.color.last ?? 0) > 0 }.map { $0.area.boundingBoxOfPath }
                .filter { $0.width > 0 && $0.height > 0 }
            let bounds = shown.reduce(CGRect.null) { $0.union($1) }
            #expect(!bounds.isNull && bounds.height > 20 && all.insetBy(dx: -4, dy: -4).contains(bounds), "\(name) is drawn in \(bounds)")
        }
        for graph in WaveformGraph.allCases { check(graph.name) { WaveformPreview.picture(of: graph, at: moment) } }
        for style in WaveformTiles.styles { check(style.name) { WaveformPreview.picture(ofStyle: style.effect, at: moment) } }
        print("Waveform tiles: " + took.sorted { $0.time > $1.time }.map { "\($0.name) \($0.time / .milliseconds(1)) ms" }.joined(separator: ", "))
    }

    /// A wave fills its tile whether the sound is at full scale or quiet.
    @Test(arguments: [5.5, 2])
    func aWaveFillsItsTile(at time: Double) throws {
        let sound = try #require(try WaveformFixture().sound)
        for graph in [WaveformGraph.wave, .filled, .area, .dots] {
            let picture = WaveformPreview.picture(of: graph, at: .init(sound: sound, time: time))
            let bounds = picture.paints.reduce(CGRect.null) { $0.union($1.area.boundingBoxOfPath) }
            #expect(bounds.minY > -2 && bounds.maxY < WaveformPreview.frame.height + 2 && bounds.height > 30, "\(graph.name) at \(time) is drawn in \(bounds)")
        }
    }

    // MARK: The sound, both ways

    /// Beside the frequencies is the loudness, and beside the loudness the
    /// frequencies, each as tall as what was heard.
    @Test func bothWaysOfLookingAtTheSoundAreShown() throws {
        typealias Chart = WaveformOverviewChart
        #expect([WaveformMode.wave, .spectrum, .spectrogram].allSatisfy { Chart.Kind(beside: $0) == .overTime })
        #expect(Chart.Kind(beside: .level) == .bassToTreble)
        let sound = try #require(try WaveformFixture().sound)
        // A tone at 1 kHz, at full scale.
        let heard = WaveformListening(.init(sound: sound, time: 5.5))
        let overTime = Chart.shares(.overTime, heard), bands = Chart.shares(.bassToTreble, heard)
        #expect(overTime.count == WaveformListening.levelCount && (overTime.last ?? 0) > 0.5)
        let loudest = try #require(bands.indices.max { bands[$0] < bands[$1] })
        #expect(abs(log2(WaveformListening.frequencies[loudest] / 1000)) < 0.2)
        #expect(Chart.shares(.overTime, nil).isEmpty)
        let plot = CGRect(x: 0, y: 0, width: 100, height: 40)
        #expect(Chart.shape([0, 1, 0.5], isMirrored: true, in: plot).boundingRect == plot)
        #expect(Chart.shape([0, 0.5, 0], isMirrored: false, in: plot).boundingRect == CGRect(x: 0, y: 20, width: 100, height: 20))
    }

    // MARK: Along a path

    @Test func graphsAndStylesStayOnThePath() throws {
        var wave = Effect(kind: .waveform)
        wave.changeControl(.waveShape) { $0.choice = WaveformShape.path.rawValue }
        WaveformGraph.rays.apply(to: &wave)
        #expect(wave.choice(.waveShape, as: WaveformShape.self) == .path)
        #expect(WaveformGraph.current(of: wave) == .rays)
        let ring = try #require(LookRecipes.waveformStyles.first { $0.0 == "Ring" }?.1.first)
        wave.takeWaveformStyle(ring)
        #expect(wave.choice(.waveShape, as: WaveformShape.self) == .path)
        #expect(!wave.waveformShows(.waveStart) && !wave.waveformShows(.waveRadius))
    }

    @Test func theShapeFollowedIsTheLastOneAboveIt() {
        let square = Effect(kind: .rectangle), star = Effect(kind: .star), words = Effect(kind: .text), wave = Effect(kind: .waveform)
        let below = Effect(kind: .ellipse)
        var hidden = Effect(kind: .polygon)
        hidden.enabled = false
        var stack = [square, star, hidden, words, wave, below]
        #expect(stack.shapeFollowed(by: wave.id)?.id == star.id)
        #expect(stack.followingNote(for: stack[4]) == nil)
        // Another goes right above it, and it follows that one.
        stack.drawWaveform(wave.id, along: below.id)
        #expect(stack.map(\.id) == [square.id, star.id, hidden.id, words.id, below.id, wave.id])
        #expect(stack.shapeFollowed(by: wave.id)?.id == below.id)
        #expect(stack.last?.choice(.waveShape, as: WaveformShape.self) == .path)
        // Alone, there is nothing to follow, which is said.
        #expect([stack[5]].followingNote(for: stack[5]) != nil)
    }

    @Test func aPathToDrawGoesAboveItUnpainted() throws {
        let wave = Effect(kind: .waveform)
        var stack = [Effect(kind: .rectangle), wave]
        let added = stack.addPathForWaveform(wave.id)
        let path = try #require(added)
        #expect(stack.map(\.kind) == [.rectangle, .path, .waveform])
        #expect(stack[1].id == path)
        #expect(stack[1].control(.fill)?.enabled == false && stack[1].control(.stroke)?.enabled == false)
    }

    /// The square above it, painted or not, is what the folding hands it.
    @Test func itIsDrawnOutOfTheShapeAboveIt() throws {
        let fixture = try WaveformFixture()
        let center = CGPoint(x: 960, y: 540)
        var square = Effect(kind: .rectangle)
        square.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [400, 400])) }
        for paint in [ControlKind.fill, .stroke] { square.changeControl(paint) { $0.enabled = false } }
        var wave = Effect(kind: .waveform)
        wave.sizeShape(to: CGSize(width: 1920, height: 1080))
        WaveformGraph.bars.apply(to: &wave)
        wave.changeControl(.waveShape) { $0.choice = WaveformShape.path.rawValue }
        wave.changeControl(.waveSamples) { $0.number = AnimatedValue(ComponentValue(values: [80])) }
        func step(_ effects: [Effect]) -> WaveformStep? {
            StackFolding.steps(effects: effects, anchorPoint: AnimatedValue(.zero), at: .zero, center: center, timelineTime: CMTime(value: 6, timescale: 1))
                .compactMap { made -> WaveformStep? in
                    guard case .waveform(let step) = made else { return nil }
                    return step
                }.first
        }
        let followed = try #require(step([square, wave]))
        let path = try #require(followed.setup.path)
        #expect(path.closed && abs(path.length - 1600) < 1)
        let paints = WaveformDrawing.paints(followed, sound: fixture.sound, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let box = paints.reduce(CGRect.null) { $0.union($1.area.boundingBoxOfPath) }
        // The tone's bars stand out of the square, and none reaches in.
        try #require(!box.isNull)
        let around = box.union(CGRect(x: 760, y: 340, width: 400, height: 400))
        #expect(around.width > 420 || around.height > 420, "the bars are at \(box)")
        #expect(!box.intersects(CGRect(x: 770, y: 350, width: 380, height: 380)), "the bars are at \(box)")
        // A path moved is another picture.
        var moved = square
        moved.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [50, 0])) }
        #expect(step([moved, wave])?.keyText != followed.keyText)
        // With none above, nothing is drawn.
        let alone = try #require(step([wave]))
        #expect(WaveformDrawing.paints(alone, sound: fixture.sound, frame: .zero).isEmpty)
    }

    // MARK: The sound

    @Test func theLoudestAndQuietestRunsAreFound() {
        let levels = [-20.0, -20, -90, -90, -40, -40, -10, -5, -20]
        #expect(WaveformStretch.loudest.start(in: levels, count: 2) == 6)
        // Not the silence.
        #expect(WaveformStretch.quietest.start(in: levels, count: 2) == 4)
        #expect(WaveformStretch.quietest.start(in: [-90, -90, -90], count: 2) == 0)
        #expect(WaveformStretch.loudest.start(in: [-90], count: 2) == nil)
    }

    @Test func aStretchIsFoundInTheSoundItself() throws {
        let sound = try #require(try WaveformFixture().sound)
        let loud = try #require(WaveformListening.find(.loudest, of: sound, from: 0, to: 8, length: 2))
        #expect(abs(loud - 5) < 0.2)
        let quiet = try #require(WaveformListening.find(.quietest, of: sound, from: 0, to: 8, length: 2))
        #expect(quiet <= 1.1)
        #expect(WaveformListening.find(.loudest, of: WaveformSound(sources: [], fingerprint: 1), from: 0, to: 8, length: 2) == nil)
    }

    @Test func whatIsHeardIsInDecibels() throws {
        let sound = try #require(try WaveformFixture().sound)
        let loud = WaveformListening(WaveformListening.Moment(sound: sound, time: 6))
        let peak = try #require(loud.bands.indices.max { loud.bands[$0] < loud.bands[$1] })
        #expect(abs(WaveformListening.frequencies[peak] - 1000) < 80)
        // Though no band is at 1000 Hz itself.
        #expect(loud.bands[peak] > -3)
        #expect(loud.levels.count == WaveformListening.levelCount)
        #expect(abs((loud.levels.last ?? -99)) < 1)
        // Four seconds back, half a second into the quiet part.
        #expect(abs((loud.levels.first ?? 0) + 26) < 2)
    }

    /// The curve shown is the drawing's own, so its handles are on it.
    @Test func theResponsesHandlesAreOnItsCurve() {
        let response = WaveformResponse(attack: 0.1, release: 0.3, hold: 0.2)
        let curve = response.curve
        func value(at time: Double) -> WaveformResponse.Point? { curve.min { abs($0.time - time) < abs($1.time - time) } }
        #expect(abs((value(at: response.time(of: .attack))?.value ?? 0) - response.level(of: .attack)) < 0.12)
        #expect(abs((value(at: response.time(of: .release))?.value ?? 0) - response.level(of: .release)) < 0.12)
        let held = value(at: response.time(of: .hold) - 0.05)
        #expect(abs((held?.peak ?? 0) - response.level(of: .hold)) < 0.05)
        // Slower ones have more time across; a drag keeps what it had.
        #expect(WaveformResponse(attack: 0, release: 2, hold: 0).length > response.length)
        #expect(WaveformResponse(attack: 0, release: 2, hold: 0, length: response.length).length == response.length)
    }
}
