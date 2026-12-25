// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Draft store")
struct DraftStoreTests {
	private static let now = Date(timeIntervalSince1970: 1_800_000_000)

	private struct Folder {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("DraftStoreTests-\(UUID().uuidString)", isDirectory: true)

		var file: URL {
			url.appendingPathComponent("Drafts.plist")
		}

		func contents() -> [String] {
			((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
		}

		func write(_ data: Data) throws {
			try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
			try data.write(to: file)
		}

		func remove() {
			try? FileManager.default.removeItem(at: url)
		}
	}

	private static func draft(
		_ conversation: String = "c", text: String = "hello", reply: StoredDraft.Reply? = nil, age: TimeInterval = 0
	) -> StoredDraft {
		StoredDraft(
			session: "s", conversation: conversation, text: text, reply: reply, edited: now.addingTimeInterval(-age)
		)
	}

	@Test("Drafts come back in the next launch with their control codes, lines and reply")
	func roundTrip() async {
		let folder = Folder()
		defer { folder.remove() }
		let drafts = [
			Self.draft("a", text: "\u{02}bold\u{02} \u{03}04red\u{03}\nsecond line"),
			Self.draft("b", reply: .init(identifier: "id", nickname: "Bob", excerpt: "quoted"), age: 1),
			Self.draft("c", reply: .init(identifier: "id", nickname: nil, excerpt: nil), age: 2),
		]

		await DraftStore(fileURL: folder.file).save(drafts, at: Self.now)

		#expect(await DraftStore(fileURL: folder.file).load(at: Self.now) == drafts)
	}

	/// What an earlier version of the application wrote has to stay readable.
	@Test("The names the file uses are fixed")
	func fileFormat() async throws {
		let folder = Folder()
		defer { folder.remove() }
		let file: [String: Any] = ["version": 1, "drafts": [[
			"session": "s", "conversation": "c", "text": "hello", "edited": Self.now,
			"reply": ["identifier": "id", "nickname": "Alice", "excerpt": "quoted"],
		]]]
		try folder.write(PropertyListSerialization.data(fromPropertyList: file, format: .xml, options: 0))

		#expect(await DraftStore(fileURL: folder.file).load(at: Self.now) == [
			Self.draft(reply: .init(identifier: "id", nickname: "Alice", excerpt: "quoted")),
		])
	}

	@Test("The newest drafts are kept up to the count, the size and the age")
	func limits() {
		let many = (0 ..< 201).map { Self.draft("\($0)", age: TimeInterval($0)) }
		#expect(DraftStore.kept(many.shuffled(), at: Self.now) == Array(many.dropLast()))

		let largest = String(repeating: "a", count: DraftStore.maximumDraftSize)
		let large = (0 ..< 17).map { Self.draft("\($0)", text: largest, age: TimeInterval($0)) }
		#expect(DraftStore.kept(large, at: Self.now) == Array(large.dropLast()))

		let small = Self.draft("small", age: 5)
		#expect(DraftStore.kept([Self.draft(text: largest + "a"), small], at: Self.now) == [small])

		let old = Self.draft("old", age: DraftStore.maximumAge + 1)
		#expect(DraftStore.kept([old, small], at: Self.now) == [small])
	}

	@Test("Drafts that expired while the application was closed are not loaded and leave the file")
	func expiry() async {
		let folder = Folder()
		defer { folder.remove() }
		await DraftStore(fileURL: folder.file).save([Self.draft()], at: Self.now)
		let later = Self.now.addingTimeInterval(DraftStore.maximumAge + 1)
		let store = DraftStore(fileURL: folder.file)

		#expect(await store.load(at: later).isEmpty)
		await store.save([], at: later)

		#expect(folder.contents().isEmpty)
	}

	@Test("A damaged file, or one a newer build wrote, is deleted and does not stop new drafts", arguments: [
		Data("not a property list".utf8),
		Data("<plist version=\"1.0\"><dict><key>version</key><integer>2</integer><key>drafts</key><array/></dict></plist>".utf8),
	])
	func unreadableFile(contents: Data) async throws {
		let folder = Folder()
		defer { folder.remove() }
		try folder.write(contents)
		let store = DraftStore(fileURL: folder.file)

		#expect(await store.load(at: Self.now).isEmpty)
		#expect(folder.contents().isEmpty)
		await store.save([Self.draft()], at: Self.now)

		#expect(await DraftStore(fileURL: folder.file).load(at: Self.now) == [Self.draft()])
	}

	@Test("A draft dated in the future counts as edited now")
	func futureDate() async {
		let folder = Folder()
		defer { folder.remove() }
		await DraftStore(fileURL: folder.file).save([Self.draft(age: -1000)], at: Self.now)

		#expect(await DraftStore(fileURL: folder.file).load(at: Self.now) == [Self.draft()])
	}
}
