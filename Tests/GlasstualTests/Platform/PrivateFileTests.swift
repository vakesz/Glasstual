// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Private file")
final nonisolated class PrivateFileTests { // nonisolated: immutable
	static let maximumSize = 1024

	private let folder: URL
	private let file: PrivateFile

	private var temporaryURL: URL {
		file.url.appendingPathExtension("tmp")
	}

	init() throws {
		folder = FileManager.default.temporaryDirectory
			.appendingPathComponent("PrivateFileTests-\(UUID().uuidString)", isDirectory: true)
		file = PrivateFile(url: folder.appendingPathComponent("File.plist"), maximumSize: Self.maximumSize)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	}

	deinit {
		try? FileManager.default.removeItem(at: folder)
	}

	private func names() throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
	}

	@Test("Contents come back, control codes included, and no file reads as nothing")
	func roundTrip() throws {
		#expect(try file.read([String].self) == nil)

		try file.write(["\u{02}bold\u{02}", "\u{03}04red"])

		#expect(try file.read([String].self) == ["\u{02}bold\u{02}", "\u{03}04red"])
	}

	@Test("The folder is made when it is missing")
	func missingFolder() throws {
		try FileManager.default.removeItem(at: folder)

		try file.write(["text"])

		#expect(try file.read([String].self) == ["text"])
	}

	@Test("Only the owner can read it and backups leave it out, also after it is replaced")
	func privacy() throws {
		for text in ["first", "second"] {
			try file.write([text])

			let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
			#expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
			let url = URL(fileURLWithPath: file.url.path)
			#expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
		}
		#expect(try names() == ["File.plist"])
	}

	/// What can be in the place of the file and is not one of its own.
	enum Unreadable: CaseIterable {
		case damaged, tooLarge, link, danglingLink, pipe, folder

		func make(at file: URL) throws {
			let folder = file.deletingLastPathComponent()
			switch self {
			case .damaged:
				try Data("not a property list".utf8).write(to: file)
			case .tooLarge:
				try PropertyListEncoder().encode([String(repeating: "a", count: PrivateFileTests.maximumSize)]).write(to: file)
			case .link:
				try FileManager.default.createSymbolicLink(
					at: file, withDestinationURL: folder.appendingPathComponent("elsewhere")
				)
			case .danglingLink:
				try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folder.appendingPathComponent("none"))
			case .pipe:
				try #require(mkfifo(file.path, 0o600) == 0)
			case .folder:
				try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
			}
		}
	}

	@Test("Anything else in its place is refused, and deleting takes only what is there", arguments: Unreadable.allCases)
	func unreadable(kind: Unreadable) throws {
		// A link leads to a readable file, which is not taken or touched.
		let elsewhere = PrivateFile(url: folder.appendingPathComponent("elsewhere"), maximumSize: Self.maximumSize)
		try elsewhere.write(["elsewhere"])
		try kind.make(at: file.url)

		#expect(throws: (any Error).self) { try self.file.read([String].self) }
		try file.delete()

		#expect(try names() == ["elsewhere"])
		#expect(try elsewhere.read([String].self) == ["elsewhere"])
	}

	@Test("A write that was cut short goes at the next read and with the file")
	func leftoverTemporaryFile() throws {
		try file.write(["text"])

		try Data("half".utf8).write(to: temporaryURL)
		#expect(try file.read([String].self) == ["text"])
		#expect(try names() == ["File.plist"])

		try Data("half".utf8).write(to: temporaryURL)
		try file.delete()
		#expect(try names().isEmpty)
	}

	@Test("A link in the place of the temporary file is replaced, not written through")
	func linkedTemporaryFile() throws {
		let target = folder.appendingPathComponent("target")
		try Data("untouched".utf8).write(to: target)
		try FileManager.default.createSymbolicLink(at: temporaryURL, withDestinationURL: target)

		try file.write(["text"])

		#expect(try Data(contentsOf: target) == Data("untouched".utf8))
		#expect(try names() == ["File.plist", "target"])
	}
}
