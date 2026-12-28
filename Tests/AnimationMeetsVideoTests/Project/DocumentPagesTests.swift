import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// PDF pages, and Illustrator files holding one, as stills.
@Suite struct DocumentPagesTests {
    /// Two pages: the first 90×60 points, white on its left half and clear
    /// on its right; the second 60×90, gray all over.
    private func writePDF(to url: URL, rotation: Int = 0, password: String? = nil) throws {
        var box = CGRect(x: 0, y: 0, width: 90, height: 60)
        let info: [CFString: Any] = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] } ?? [:]
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, info as CFDictionary))
        context.beginPDFPage(nil)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 45, height: 60))
        context.endPDFPage()
        var second = CGRect(x: 0, y: 0, width: 60, height: 90)
        context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &second, count: MemoryLayout<CGRect>.size)] as CFDictionary)
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(second)
        context.endPDFPage()
        context.closePDF()
    }

    @Test(arguments: ["pdf", "ai"]) func aPageComesInAsAStill(_ type: String) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "Logo.\(type)")
        try writePDF(to: url)
        let media = try await MediaImporter.importClip(at: url, packageURL: nil)
        #expect(media.kind == .image)
        #expect(media.codecName == "PDF")
        #expect(MediaImporter.stillSize(at: url) == CGSize(width: 90, height: 60))
        #expect(MediaImporter.stillSize(at: url, page: 2) == CGSize(width: 60, height: 90))
        #expect(DocumentPages.pageCount(of: url) == 2)

        _ = try await fixture.addClip(luma: 100)
        let added = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(added)
        let first = try await fixture.build()
        #expect(try await grayLevel(of: first, at: .zero, x: 0.4) > 240)
        // No paper: what is below shows where the page has nothing.
        let clear = try await grayLevel(of: first, at: .zero, x: 0.6)
        #expect(clear > 60 && clear < 140)

        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.page = 2 }
        let second = try await fixture.build()
        let gray = try await grayLevel(of: second, at: .zero, x: 0.5)
        #expect(gray > 90 && gray < 160)
        #expect(first.segments.map(\.key) != second.segments.map(\.key))
        // A page past the last is the last.
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.page = 9 }
        #expect(try await fixture.build().segments.map(\.key) == second.segments.map(\.key))
    }

    /// The edge down the middle is one pixel wide however large the frame.
    @Test func aPageIsAsSharpAt4KAsAtHD() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Page.pdf")
        try writePDF(to: url)
        for frame in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160)] {
            let picture = try #require(await StillImages().picture(at: url, frameSize: frame, colorSpace: .rec709))
            #expect(picture.size.height == frame.height * 2)
            let buffer = picture.buffer
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = try #require(CVPixelBufferGetBaseAddress(buffer))
            let row = (base + CVPixelBufferGetHeight(buffer) / 2 * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: Float16.self)
            let alphas = (0..<CVPixelBufferGetWidth(buffer)).map { row[$0 * 4 + 3] }
            #expect(alphas.filter { $0 > 0.02 && $0 < 0.98 }.count <= 2)
            #expect(alphas.first == 1 && alphas.last == 0)
        }
    }

    /// Each page, and one past the last, which is the last.
    @Test func aKeptPageIsDrawnWithoutOpeningItsFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Page.pdf")
        try writePDF(to: url)
        try setStamp(of: url)
        let stills = StillImages(), frame = CGSize(width: 640, height: 360)
        var kept: [StillPicture] = []
        for page in [1, 2, 9] {
            kept.append(try #require(await stills.picture(at: url, page: page, frameSize: frame, colorSpace: .rec709)))
        }
        #expect(kept.map(\.page) == [1, 2, 2])
        #expect(kept[1] === kept[2])

        try spoilKeepingStamp(url)
        for (page, picture) in zip([1, 2, 9], kept) {
            let again = await stills.picture(at: url, page: page, frameSize: frame, colorSpace: .rec709)
            #expect(again === picture, "page \(page)")
        }
    }

    @Test func aTurnedPageIsDrawnUpright() throws {
        // The page as it is, and each quarter turn, drawn by the page's own
        // rotation: the white half goes left, top, right, bottom.
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (rotation, inside) in [(0, (0.25, 0.5)), (90, (0.5, 0.25)), (180, (0.75, 0.5)), (270, (0.5, 0.75))] {
            let url = folder.appending(path: "\(rotation).pdf")
            try Self.turnedPDF(rotation).write(to: url)
            let page = try #require(DocumentPages.page(1, of: try DocumentPages.open(url)))
            let size = DocumentPages.size(of: page)
            #expect(size == (rotation % 180 == 0 ? CGSize(width: 90, height: 60) : CGSize(width: 60, height: 90)))
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            var pixels = [UInt8](repeating: 0, count: Int(size.width * size.height) * 4)
            let context = try #require(CGContext(
                data: &pixels, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            DocumentPages.draw(page, filling: size, in: context)
            func alpha(_ x: Double, _ y: Double) -> UInt8 { pixels[(Int(y * size.height) * Int(size.width) + Int(x * size.width)) * 4 + 3] }
            #expect(alpha(inside.0, inside.1) == 255, "turned \(rotation)")
            #expect(alpha(1 - inside.0, 1 - inside.1) == 0, "turned \(rotation)")
        }
    }

    /// A page whose left half is white, that says it is shown turned.
    private static func turnedPDF(_ rotation: Int) -> Data {
        let content = "1 g 0 0 45 60 re f"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 90 60] /Rotate \(rotation) /Contents 4 0 R /Resources << >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
        ]
        var text = "%PDF-1.4\n", offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 5\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        text += "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }

    @Test func whatCantBeReadSaysWhatToSaveInstead() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let postScript = Data("%!PS-Adobe-3.0 EPSF-3.0\n".utf8)
        for (name, error) in [("a.ai", MediaImportError.illustratorWithoutPDF), ("a.eps", .postScript), ("a.pdf", .unreadableImage)] {
            let url = folder.appending(path: name)
            try postScript.write(to: url)
            await #expect(throws: error) { try await MediaImporter.importClip(at: url, packageURL: nil) }
        }
        let locked = folder.appending(path: "Locked.pdf")
        try writePDF(to: locked, password: "secret")
        await #expect(throws: MediaImportError.lockedPDF) { try await MediaImporter.importClip(at: locked, packageURL: nil) }
    }

    @Test func aClipsPageIsSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pdf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Pages.pdf")
        try writePDF(to: url)
        var project = EditingProject.empty
        let added = project.importClip(try MediaImporter.importStill(at: url), intoTimeline: project.rootTimelineID)
        let placed = try #require(added)
        project.editClip(placed.clipID, in: project.rootTimelineID) { $0.page = 2 }
        let package = folder.appending(path: "Project.amv", directoryHint: .isDirectory)
        _ = try await ProjectStore.save(project, to: package)
        let opened = try await ProjectStore.load(from: package).project
        #expect(opened.clipAndLayer(placed.clipID, in: opened.rootTimelineID)?.clip.page == 2)
    }
}
