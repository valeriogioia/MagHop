// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
@testable import MessengerUI
import Testing
import UniformTypeIdentifiers

/// Several pictures added at once, for every way in that takes more than one: the first is the
/// message's photo, the others are files that follow Remove photo metadata, unless they were
/// picked in Files. The iPad's drop and Files run here too, as they share their code.
@Suite("Several pictures at once")
struct SeveralPicturesTests {
    /// A generated picture that holds a place.
    private func photo(_ type: UTType = .jpeg) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        let place: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 45.5, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 9.25, kCGImagePropertyGPSLongitudeRef: "E",
        ]
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), [kCGImagePropertyGPSDictionary: place] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// Whether image bytes hold a place.
    private func hasPlace(_ data: Data) throws -> Bool {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return properties[kCGImagePropertyGPSDictionary] != nil
    }

    /// `files` written to a folder of their own; `body` gets their addresses.
    private func withFiles<Result>(_ files: [(name: String, data: Data)], _ body: ([URL]) async throws -> Result) async throws -> Result {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = files.map { folder.appendingPathComponent($0.name) }
        for (url, file) in zip(urls, files) { try file.data.write(to: url) }
        return try await body(urls)
    }

    @Test("Mac drop and Attach…: every picture follows the option, documents stay as they are", arguments: [false, true])
    func mac(removed: Bool) async throws {
        let (jpeg, heic) = try (photo(), photo(.heic))
        let notes = Data("notes".utf8)
        let loaded = try await withFiles([("a.jpg", jpeg), ("notes.txt", notes), ("b.HEIC", heic), ("c.jpg", jpeg)]) {
            await DraftEncoding.readFiles($0)
        }
        let plan = DroppedFilesPlan(loaded)
        #expect(plan.image?.name == "a.jpg")
        var draft = AttachmentDraft()
        try draft.setPhoto(#require(plan.image?.data), name: nil)
        #expect(DroppedFilesPlan.add(plan.files, to: &draft).isEmpty)
        let ready = try await draft.settingPhotoMetadata(removed: removed)
        #expect(ready.files.map(\.name) == ["notes.txt", "b.HEIC", "c.jpg"])
        #expect(ready.files[0].data == notes)
        #expect(try hasPlace(#require(ready.fields().image?.data)) == !removed)
        for (file, added) in zip(ready.files.dropFirst(), [heic, jpeg]) {
            #expect(try hasPlace(file.data) == !removed)
            #expect((file.data == added) == !removed)
        }
    }

    @Test("iPad drop: every picture follows the option, other files stay as they are", arguments: [false, true])
    func pad(removed: Bool) async throws {
        let (jpeg, heic) = try (photo(), photo(.heic))
        let notes = Data("notes".utf8)
        var draft = AttachmentDraft()
        let (first, skipped) = DroppedAttachment.add([
            DroppedAttachment(data: jpeg, name: nil, isImage: true), DroppedAttachment(data: heic, name: nil, isImage: true),
            DroppedAttachment(data: notes, name: "notes.txt", isImage: false), DroppedAttachment(data: jpeg, name: nil, isImage: true),
        ], to: &draft)
        #expect(first == jpeg)
        #expect(skipped == 0)
        let ready = try await draft.settingPhotoMetadata(removed: removed)
        #expect(ready.files.map(\.name) == ["Dropped file", "notes.txt", "Dropped file"])
        #expect(ready.files[1].data == notes)
        for (index, added) in [(0, heic), (2, jpeg)] {
            #expect(try hasPlace(ready.files[index].data) == !removed)
            #expect((ready.files[index].data == added) == !removed)
        }
    }

    @Test("Files on iPhone and iPad: photos stay the files they are", arguments: [false, true])
    func files(removed: Bool) async throws {
        let (jpeg, heic) = try (photo(), photo(.heic))
        let draft = try await withFiles([("a.jpg", jpeg), ("b.heic", heic)]) { urls in
            var draft = AttachmentDraft()
            #expect(DraftEncoding.addPickedFiles(urls, to: &draft) == 0)
            return draft
        }
        let ready = try await draft.settingPhotoMetadata(removed: removed)
        #expect(ready == draft)
        #expect(ready.photo == nil)
        #expect(ready.files.map(\.data) == [jpeg, heic])
    }

    /// A generated drawing that names an author, which must stay.
    private static let drawing = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <!-- A drawing -->
    <svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><metadata>Author</metadata></svg>
    """.utf8)

    /// The places of a drawing among the items: alone, first and later.
    private static let places: [[String]] = [["d.svg"], ["d.svg", "a.jpg"], ["a.jpg", "d.svg", "b.jpg"]]

    @Test("Mac drop and Attach…: an SVG is a document, alone, first or later", arguments: places, [false, true])
    func macDrawing(names: [String], removed: Bool) async throws {
        let jpeg = try photo()
        let loaded = try await withFiles(names.map { ($0, $0 == "d.svg" ? Self.drawing : jpeg) }) { await DraftEncoding.readFiles($0) }
        let plan = DroppedFilesPlan(loaded)
        #expect(plan.image?.name == (names.contains("a.jpg") ? "a.jpg" : nil))
        var draft = AttachmentDraft()
        #expect(DroppedFilesPlan.add(plan.files, to: &draft).isEmpty)
        let ready = try await draft.settingPhotoMetadata(removed: removed)
        #expect(ready.files.map(\.name) == names.filter { $0 != "a.jpg" })
        #expect(ready.files.first?.data == Self.drawing)
        #expect(ready.files.first?.isPicture == false)
    }

    @Test("iPad drop: an SVG is a document, alone, first or later", arguments: places, [false, true])
    func padDrawing(names: [String], removed: Bool) async throws {
        let jpeg = try photo()
        var draft = AttachmentDraft()
        let items = names.map { DroppedAttachment(data: $0 == "d.svg" ? Self.drawing : jpeg, name: nil, isImage: true) }
        let (first, skipped) = DroppedAttachment.add(items, to: &draft)
        #expect(first == (names.contains("a.jpg") ? jpeg : nil))
        #expect(skipped == 0)
        let ready = try await draft.settingPhotoMetadata(removed: removed)
        #expect(ready.files.count == names.filter { $0 != "a.jpg" }.count)
        #expect(ready.files.first?.data == Self.drawing)
    }

    @Test("Photos and a video dropped together are refused; a drawing beside a video is a file")
    func photosBesideVideo() throws {
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        try Data([1]).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let clip = try PickedVideo(copying: source)
        defer { clip.discard() }
        let video = DroppedAttachment(data: Data(), name: nil, isImage: false, video: clip)
        let picture = DroppedAttachment(data: try photo(), name: nil, isImage: true)
        let drawing = DroppedAttachment(data: Self.drawing, name: nil, isImage: true)
        let notes = DroppedAttachment(data: Data([1]), name: "notes.txt", isImage: false)
        #expect(DroppedAttachment.mixesPhotosAndVideo([picture, video]))
        #expect(DroppedAttachment.mixesPhotosAndVideo([video, notes, picture]))
        #expect(!DroppedAttachment.mixesPhotosAndVideo([video, notes, drawing]))
        #expect(!DroppedAttachment.mixesPhotosAndVideo([picture, picture, notes]))
    }

    @Test("Files on iPhone and iPad: an SVG stays the file it is", arguments: [false, true])
    func filesDrawing(removed: Bool) async throws {
        let draft = try await withFiles([("d.svg", Self.drawing)]) { urls in
            var draft = AttachmentDraft()
            #expect(DraftEncoding.addPickedFiles(urls, to: &draft) == 0)
            return draft
        }
        #expect(try await draft.settingPhotoMetadata(removed: removed) == draft)
    }

    @Test("A picture that cannot be read is sent as it is with the option off, and not at all with it on")
    func unreadable() async throws {
        let damaged = Data("no image".utf8)
        let loaded = try await withFiles([("a.jpg", damaged)]) { await DraftEncoding.readFiles($0) }
        var draft = AttachmentDraft()
        #expect(DroppedFilesPlan.add(DroppedFilesPlan(loaded).files, to: &draft).isEmpty)
        #expect(try await draft.settingPhotoMetadata(removed: false).files.map(\.data) == [damaged])
        let ready = draft
        await #expect(throws: AttachmentDraft.PhotoMetadataError(name: "a.jpg")) { try await ready.settingPhotoMetadata(removed: true) }
    }
}
#endif
