import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A cursor left by something that is gone (`StrayCursor`). The app is
/// never the active one in a test, so the system sets no cursor of its own:
/// each is set here as the system or a view would.
extension EventSuites {
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct StrayCursorTests {
    private struct Host: View {
        @State private var value = 10.0

        var body: some View {
            VStack(spacing: 20) {
                Text("Words to copy out of here").textSelection(.enabled).frame(height: 40)
                Text("Plain").frame(height: 40)
                NumericField(value: value) { value = $0 }.frame(height: 40)
            }
            .frame(width: 300, height: 200)
        }
    }

    private static let words = CGPoint(x: 150, y: 40), plain = CGPoint(x: 150, y: 100), number = CGPoint(x: 150, y: 160)

    @MainActor private final class Pointer { var at = StrayCursorTests.plain }

    private func watched(_ body: (EventHarness, Pointer) async throws -> Void) async throws {
        let harness = EventHarness(Host(), size: CGSize(width: 300, height: 200)), pointer = Pointer(), window = harness.window
        StrayCursor.pointer = { (window, CGPoint(x: pointer.at.x, y: 200 - pointer.at.y)) }
        StrayCursor.install()
        defer {
            StrayCursor.uninstall()
            StrayCursor.pointer = StrayCursor.whereItIs
            NSCursor.arrow.set()
        }
        try await harness.settle(300)
        try await body(harness, pointer)
    }

    /// Return and the keypad's Enter close a value's field under the
    /// pointer, which needn't move for the arrow to be back.
    @Test(arguments: [UInt16(36), 76]) func aFieldClosingUnderThePointerTakesItsIBeam(key: UInt16) async throws {
        try await watched { harness, pointer in
            pointer.at = Self.number
            try await harness.click(at: Self.number)
            try await waitUntil("the value to open for typing") { harness.window.firstResponder is NSTextView }
            NSCursor.iBeam.set()
            harness.mouse(.mouseMoved, at: Self.number)
            try await harness.settle(200)
            #expect(NSCursor.current == .iBeam)
            harness.key(code: key, characters: key == 36 ? "\r" : "\u{3}")
            try await waitUntil("the arrow") { NSCursor.current == .arrow }
            #expect(!(harness.window.firstResponder is NSTextView))
        }
    }

    @Test func anIBeamStaysOverTextToSelectAndGoesBesideIt() async throws {
        try await watched { harness, pointer in
            pointer.at = Self.words
            NSCursor.iBeam.set()
            harness.mouse(.mouseMoved, at: Self.words)
            try await harness.settle(200)
            #expect(NSCursor.current == .iBeam)
            pointer.at = Self.plain
            harness.mouse(.mouseMoved, at: Self.plain)
            try await waitUntil("the arrow") { NSCursor.current == .arrow }
        }
    }

    /// Another view's own cursor is its to put back.
    @Test func otherCursorsAreLeftAlone() async throws {
        try await watched { harness, _ in
            NSCursor.crosshair.set()
            harness.mouse(.mouseMoved, at: Self.plain)
            try await harness.settle(200)
            #expect(NSCursor.current == .crosshair)
        }
    }
}
}
