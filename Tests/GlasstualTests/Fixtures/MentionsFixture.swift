// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual

/** A list of mentions over a file of its own, with the lines and conversations
 to fill it from. The directory goes when the fixture does. */
@MainActor
final class MentionsFixture {
	let directory: URL
	let fileURL: URL
	/// What the setting that keeps the list answers.
	var isKept = true

	init() throws {
		directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("mentions-\(UUID().uuidString)", isDirectory: true)
		fileURL = directory.appendingPathComponent("Mentions.plist", isDirectory: false)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
	}

	isolated deinit {
		try? setDirectoryIsWritable(true)
		try? FileManager.default.removeItem(at: directory)
	}

	/// The list as one launch of the application has it. The default interval is
	/// longer than any test, so what reaches the file did not wait for it.
	func makeMentions(writeInterval: Duration = .seconds(3600)) -> Mentions {
		Mentions(store: MentionStore(fileURL: fileURL), writeInterval: writeInterval, isKept: { [self] in isKept })
	}

	/// A list that has read `records` from the file.
	func makeMentions(holding records: [MentionRecord]) async throws -> Mentions {
		try await store(records)
		let mentions = makeMentions()
		mentions.start()
		await mentions.flush()
		return mentions
	}

	func store(_ records: [MentionRecord]) async throws {
		try await MentionStore(fileURL: fileURL).save(records)
	}

	/// What the next launch would read. It looks at the file alone, because a
	/// second store would clear away a write the first is in the middle of.
	func storedRecords() -> [MentionRecord] {
		guard let data = try? Data(contentsOf: fileURL) else { return [] }
		return (try? PropertyListDecoder().decode(MentionFile.self, from: data))?.mentions ?? []
	}

	func storedText() -> [String] {
		storedRecords().map(\.text)
	}

	/// The names of everything in the directory, hidden files included.
	func files() throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
	}

	func setDirectoryIsWritable(_ isWritable: Bool) throws {
		try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o700 : 0o500], ofItemAtPath: directory.path)
	}

	static func line(
		_ body: String, by nickname: String = "alice", messageIdentifier: String? = nil, at seconds: TimeInterval = 100
	) -> ChatLine {
		var line = ChatLine()
		line.messageBody = body
		line.nickname = nickname
		line.lineType = .privateMessage
		line.messageIdentifier = messageIdentifier
		line.receivedAt = Date(timeIntervalSince1970: seconds)
		return line
	}

	static func record(
		_ text: String,
		by nickname: String = "alice",
		line: String = UUID().uuidString,
		messageIdentifier: String? = nil,
		server: String = "server",
		network: String = "Network",
		conversation: String = "conversation",
		named conversationName: String = "#chan",
		at seconds: TimeInterval = 100
	) -> MentionRecord {
		MentionRecord(
			lineIdentifier: line,
			messageIdentifier: messageIdentifier,
			serverIdentifier: server,
			conversationIdentifier: conversation,
			networkName: network,
			conversationName: conversationName,
			nickname: nickname,
			text: text,
			date: Date(timeIntervalSince1970: seconds)
		)
	}
}
