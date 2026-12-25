// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

/// One conversation's unsent text as the drafts file holds it.
nonisolated struct StoredDraft: Codable, Equatable, Sendable {
	/// The message a draft answers in public. There is no form for a private
	/// reply, which is never stored.
	struct Reply: Codable, Equatable, Sendable {
		let identifier: String
		let nickname: String?
		let excerpt: String?
	}

	/// The identifiers of the connection and of the conversation in it. Both
	/// have to match for the text to come back.
	let session: String
	let conversation: String
	/// The text with its formatting as IRC control codes.
	let text: String
	let reply: Reply?
	var edited: Date

	/// What the draft counts for against the limits of the file.
	var size: Int {
		[text, reply?.identifier, reply?.nickname, reply?.excerpt].reduce(0) { $0 + ($1?.utf8.count ?? 0) }
	}
}

/// The drafts file.
private nonisolated struct DraftFile: Codable, Sendable {
	static let currentVersion = 1

	var version = Self.currentVersion
	let drafts: [StoredDraft]
}

/** The text the reader typed and did not send, kept from one launch to the next.

 A file that cannot be read is deleted and the store starts empty: a copy kept
 of it would outlive the conversations in it and the setting. */
actor DraftStore {
	static let maximumCount = 200
	static let maximumDraftSize = 64 * 1024
	static let maximumTotalSize = 1024 * 1024
	static let maximumAge: TimeInterval = 30 * 24 * 60 * 60
	/// More than any file this store writes.
	private static let maximumFileSize = 4 * 1024 * 1024

	private static let logger = Logger(subsystem: LogSubsystem.current, category: "Drafts")

	private let file: PrivateFile?
	/// What the file holds, once it has been read or written.
	private var stored: [StoredDraft]?

	/// `nil` stores nothing, which is what is left when the application has no
	/// support directory.
	init(fileURL: URL?) {
		file = fileURL.map { PrivateFile(url: $0, maximumSize: Self.maximumFileSize) }
	}

	/// The drafts that are not too old, newest first.
	func load(at now: Date = .now) -> [StoredDraft] {
		do {
			let contents = try file?.read(DraftFile.self) ?? DraftFile(drafts: [])
			guard contents.version == DraftFile.currentVersion else { throw CocoaError(.fileReadCorruptFile) }
			let drafts = contents.drafts
			stored = drafts
			return Self.kept(drafts.map { draft in
				var draft = draft
				/* One from the future, written while the clock was wrong, would
				 otherwise outlive the age limit. */
				draft.edited = min(draft.edited, now)
				return draft
			}, at: now)
		} catch {
			Self.logger.error("The drafts are unreadable and are deleted: \(error.localizedDescription, privacy: .public)")
			removeAll()
			return []
		}
	}

	/// Makes `drafts` everything the file holds, within its limits. Without
	/// any there is no file.
	func save(_ drafts: [StoredDraft], at now: Date = .now) {
		let kept = Self.kept(drafts, at: now)
		guard kept.isEmpty == false else {
			removeAll()
			return
		}
		guard kept != stored else { return }
		do {
			try file?.write(DraftFile(drafts: kept))
			stored = kept
		} catch {
			stored = nil
			Self.logger.error("Could not write the drafts: \(error.localizedDescription, privacy: .public)")
		}
	}

	/// Deletes everything the store ever wrote.
	func removeAll() {
		stored = nil
		do {
			try file?.delete()
		} catch {
			Self.logger.error("Could not delete the drafts: \(error.localizedDescription, privacy: .public)")
		}
	}

	/// What of `drafts` fits the limits, newest first. The oldest go first, and
	/// a draft too large to store is left out rather than cut.
	static func kept(_ drafts: [StoredDraft], at now: Date) -> [StoredDraft] {
		let candidates = drafts
			.filter { $0.size <= maximumDraftSize && now.timeIntervalSince($0.edited) <= maximumAge }
			.sorted { ($0.edited, $0.conversation) > ($1.edited, $1.conversation) }
			.prefix(maximumCount)
		var total = 0
		return Array(candidates.prefix { draft in
			total += draft.size
			return total <= maximumTotalSize
		})
	}
}
