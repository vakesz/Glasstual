// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreGraphics
import Foundation
@testable import Glasstual
import ImageIO
import Testing
import UniformTypeIdentifiers

/// The copies are private, bounded, made of regular files only, and say
/// nothing about where a photo was taken.
@MainActor
@Suite("File upload staging")
struct FileUploadStagingTests {
	@MainActor
	private final class Fixture {
		let root = FileManager.default.temporaryDirectory
			.appendingPathComponent("FileUploadStagingTests-\(UUID().uuidString)", isDirectory: true)
		var folder: URL {
			root.appendingPathComponent("Copies", isDirectory: true)
		}

		init() throws {
			try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		}

		func write(_ data: Data, as name: String) throws -> URL {
			let url = root.appendingPathComponent(name)
			try data.write(to: url)
			return url
		}

		var copies: [String] {
			(try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
		}

		isolated deinit {
			try? FileManager.default.removeItem(at: root)
		}
	}

	private static func permissions(_ url: URL) throws -> Int? {
		try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
	}

	/// A picture whose metadata carries a place and a camera.
	private static func photo(_ type: UTType, placeName: String? = nil) throws -> Data {
		let context = try #require(CGContext(
			data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
		))
		context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
		context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
		let image = try #require(context.makeImage())
		let data = NSMutableData()
		let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
		CGImageDestinationAddImage(destination, image, [
			kCGImagePropertyIPTCDictionary: placeName.map { [kCGImagePropertyIPTCCity: $0] } ?? [:],
			kCGImagePropertyGPSDictionary: [
				kCGImagePropertyGPSLatitude: 47.4979, kCGImagePropertyGPSLatitudeRef: "N",
				kCGImagePropertyGPSLongitude: 19.0402, kCGImagePropertyGPSLongitudeRef: "E",
			],
			kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Camera"],
			kCGImagePropertyOrientation: 6,
		] as CFDictionary)
		try #require(CGImageDestinationFinalize(destination))
		return data as Data
	}

	private static func properties(_ data: Data) throws -> [CFString: Any] {
		let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
		return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
	}

	// MARK: - Location

	@Test("The place a photo was taken is gone from the copy, and the original keeps it", arguments: [
		UTType.jpeg, .png, .heic, .tiff,
	])
	func location(type: UTType) async throws {
		let fixture = try Fixture()
		let photo = try Self.photo(type)
		try #require(Self.properties(photo)[kCGImagePropertyGPSDictionary] != nil)
		let original = try fixture.write(photo, as: "photo." + #require(type.preferredFilenameExtension))

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([.file(original)])

		let file = try #require(staged.first)
		let sent = try Data(contentsOf: file.url)
		let properties = try Self.properties(sent)
		#expect(properties[kCGImagePropertyGPSDictionary] == nil)
		#expect(sent.range(of: Data("GPSLatitude".utf8)) == nil)
		#expect(properties[kCGImagePropertyPixelWidth] as? Int == 16)
		// Without its orientation a photo would arrive on its side.
		#expect(properties[kCGImagePropertyOrientation] as? Int == 6)
		#expect(file.locationMayRemain == false)
		#expect(file.byteCount == Int64(sent.count))
		#expect(file.contentType == type.preferredMIMEType)
		guard case .image = file.preview else {
			Issue.record("no picture for the sheet")
			return
		}
		#expect(try Data(contentsOf: original) == photo)
		#expect(fixture.copies.count == 1)
	}

	@Test("The name of the place goes with its coordinates", arguments: [UTType.jpeg, .png, .heic, .tiff])
	func placeName(type: UTType) async throws {
		let fixture = try Fixture()
		let photo = try Self.photo(type, placeName: "Esztergom")
		try #require(photo.range(of: Data("Esztergom".utf8)) != nil)
		let original = try fixture.write(photo, as: "photo." + #require(type.preferredFilenameExtension))

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([.file(original)])

		let file = try #require(staged.first)
		let sent = try Data(contentsOf: file.url)
		#expect(sent.range(of: Data("Esztergom".utf8)) == nil)
		#expect(try Self.properties(sent)[kCGImagePropertyGPSDictionary] == nil)
		#expect(try Self.properties(sent)[kCGImagePropertyOrientation] as? Int == 6)
		#expect(file.locationMayRemain == false)
	}

	@Test("A video, or a photo this Mac cannot read, is marked as perhaps telling the place", arguments: ["film.mov", "photo.jpg"])
	func locationMayRemain(name: String) async throws {
		let fixture = try Fixture()
		let original = try fixture.write(Data("not really".utf8), as: name)

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([.file(original)])

		#expect(staged.map(\.locationMayRemain) == [true])
	}

	// MARK: - The copy

	@Test("A copy holds what the file held when it was chosen, and only its owner can read it")
	func privateCopy() async throws {
		let fixture = try Fixture()
		let original = try fixture.write(Data("before".utf8), as: "notes.txt")

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([.file(original)])
		try Data("after".utf8).write(to: original)

		let file = try #require(staged.first)
		#expect(try Data(contentsOf: file.url) == Data("before".utf8))
		#expect(file.name == "notes.txt")
		#expect(file.preview == .text("before"))
		#expect(file.byteCount == 6)
		#expect(try Self.permissions(file.url) == 0o600)
		#expect(try Self.permissions(fixture.folder) == 0o700)
	}

	@Test("The beginning of a text is shown whole up to a character that was cut, and not at all when it is no text")
	func textPreview() async throws {
		let fixture = try Fixture()
		let long = try fixture.write(Data(("a" + String(repeating: "é", count: 2000)).utf8), as: "long.txt")
		let binary = try fixture.write(Data([0xFF, 0xFE, 0xFF, 0xFE, 0xFF, 0xFE]), as: "binary.txt")

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([.file(long), .file(binary)])

		#expect(staged.map(\.preview) == [.text("a" + String(repeating: "é", count: 1023)), .text("")])
	}

	@Test("Pasted text and images are named for what they are")
	func pastedContent() async throws {
		let fixture = try Fixture()
		let png = try Self.photo(.png)

		let staged = try await FileUploadStaging(folder: fixture.folder).stage([
			.text("one\ntwo"), .image(png), .image(Self.photo(.tiff)),
		])

		#expect(staged.map(\.name) == ["paste.txt", "image.png", "image.png"])
		#expect(staged.map(\.contentType) == ["text/plain; charset=utf-8", "image/png", "image/png"])
		#expect(try Data(contentsOf: staged[0].url) == Data("one\ntwo".utf8))
		for file in staged.dropFirst() {
			#expect(try Self.properties(Data(contentsOf: file.url))[kCGImagePropertyGPSDictionary] == nil)
		}
	}

	// MARK: - What is refused

	@Test("A folder, a link and a pipe are not files to upload")
	func irregularFiles() async throws {
		let fixture = try Fixture()
		let target = try fixture.write(Data("secret".utf8), as: "target.txt")
		let link = fixture.root.appendingPathComponent("link.txt")
		try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
		let pipe = fixture.root.appendingPathComponent("pipe")
		try #require(mkfifo(pipe.path, 0o600) == 0)
		let staging = FileUploadStaging(folder: fixture.folder)

		for url in [fixture.root, link, pipe] {
			await #expect(throws: FileUploadError.notAFile) { try await staging.stage([.file(url)]) }
		}
		await #expect(throws: FileUploadError.unreadableFile) {
			try await staging.stage([.file(fixture.root.appendingPathComponent("missing"))])
		}
		#expect(fixture.copies.isEmpty)
	}

	@Test("A Finder alias is refused rather than uploaded in place of its file")
	func alias() async throws {
		let fixture = try Fixture()
		let target = try fixture.write(Data("secret".utf8), as: "target.txt")
		let alias = fixture.root.appendingPathComponent("alias.txt")
		try URL.writeBookmarkData(
			target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil),
			to: alias
		)

		await #expect(throws: FileUploadError.notAFile) {
			try await FileUploadStaging(folder: fixture.folder).stage([.file(alias)])
		}
	}

	@Test("Too large, or too many, is refused and leaves nothing behind")
	func limits() async throws {
		let fixture = try Fixture()
		let small = try fixture.write(Data(count: 10), as: "small")
		let large = try fixture.write(Data(count: 11), as: "large")
		let staging = FileUploadStaging(folder: fixture.folder, maximumFileSize: 10)

		await #expect(throws: FileUploadError.tooLarge) { try await staging.stage([.file(small), .file(large)]) }
		await #expect(throws: FileUploadError.tooLarge) { try await staging.stage([.text("eleven byte")]) }
		await #expect(throws: FileUploadError.tooManyFiles) {
			try await staging.stage(Array(repeating: .file(small), count: FileUploadStaging.maximumFileCount + 1))
		}
		#expect(fixture.copies.isEmpty)
	}

	/// A file can grow after its size was read.
	@Test("The copy stops at the limit whatever size the file had")
	func boundedCopy() throws {
		let fixture = try Fixture()
		let source = try FileHandle(forReadingFrom: fixture.write(Data(count: 3 << 20), as: "source"))
		let copy = try fixture.write(Data(), as: "copy")
		let destination = try FileHandle(forWritingTo: copy)

		#expect(throws: FileUploadError.tooLarge) {
			try FileUploadStaging.copy(from: source, to: destination, limit: 2 << 20)
		}

		#expect(try Data(contentsOf: copy).count <= 2 << 20)
	}

	// MARK: - Leftovers

	@Test("The next launch removes what the last one left, and nothing made since")
	func leftovers() async throws {
		let fixture = try Fixture()
		_ = try await FileUploadStaging(folder: fixture.folder).stage([.text("left")])
		try #require(fixture.copies.count == 1)

		let staging = FileUploadStaging(folder: fixture.folder)
		await staging.removeLeftovers()
		#expect(FileManager.default.fileExists(atPath: fixture.folder.path) == false)

		let staged = try await staging.stage([.text("new")])
		await staging.removeLeftovers()
		#expect(fixture.copies.count == 1)
		await staging.remove(staged)
		#expect(fixture.copies.isEmpty)
	}

	@Test("A link in the folder's place is replaced, not followed")
	func linkedFolder() async throws {
		let fixture = try Fixture()
		let elsewhere = fixture.root.appendingPathComponent("Elsewhere", isDirectory: true)
		try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: false)
		try Data("kept".utf8).write(to: elsewhere.appendingPathComponent("kept"))
		try FileManager.default.createSymbolicLink(at: fixture.folder, withDestinationURL: elsewhere)

		_ = try await FileUploadStaging(folder: fixture.folder).stage([.text("new")])

		#expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path) == ["kept"])
		#expect(fixture.copies.count == 1)
	}
}
