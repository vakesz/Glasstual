// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// One mention as the list draws it.
nonisolated struct MentionRow: Equatable, Identifiable {
	let record: MentionRecord
	/// Whether the conversation it was said in still exists.
	let conversationExists: Bool

	var id: MentionRecord.ID {
		record.id
	}

	/// How long ago the message arrived, as of `now`. The table redraws this
	/// every minute with the minute's start, which a new message is later than.
	@MainActor
	func timeLabel(relativeTo now: Date) -> String {
		DateFormatting.relativeTime(of: record.date, relativeTo: max(now, record.date))
	}

	/// The row as the pasteboard gets it. The time is written out in full: "5
	/// minutes ago" is wrong by the time it is pasted anywhere.
	var copyText: String {
		[
			record.date.formatted(date: .abbreviated, time: .shortened),
			record.networkName, record.conversationName, record.nickname, record.text,
		].joined(separator: "\t")
	}
}

/// Which servers the list shows.
nonisolated enum MentionServerFilter: Hashable, Sendable {
	case all
	case server(String)
}

/// A server the filter offers.
nonisolated struct MentionServer: Equatable, Identifiable, Sendable {
	let id: String
	let name: String
}

/// Where opening a mention ended.
nonisolated enum MentionRevealOutcome: Equatable, Sendable {
	case shown
	/// The conversation is open, and the message is in neither its history nor
	/// the server's.
	case messageMissing
	case conversationMissing
}

/// What the Mentions list asks of the application.
struct MentionsDependencies {
	let mentions: Mentions
	/// The servers the application has, in the order the sidebar lists them.
	let servers: () -> [MentionServer]
	let conversationExists: (MentionRecord) -> Bool
	let reveal: (MentionRecord) async -> MentionRevealOutcome
}

/** What the Mentions window shows: the kept mentions, narrowed to a server and
 to a search, in the order the reader sorted them.

 The rows are made when the list, the filter, the search or the order changes,
 not each time the view asks. */
@MainActor
@Observable
final class MentionsModel {
	private(set) var rows: [MentionRow] = []
	/// The servers the filter offers: the ones there are, then the ones only
	/// listed mentions still name.
	private(set) var servers: [MentionServer] = []
	var selection: Set<MentionRow.ID> = []
	/// Why the last row the reader opened could not be shown.
	var revealFailure: MentionRevealOutcome?

	var filter = MentionServerFilter.all {
		didSet { refresh() }
	}

	var searchText = "" {
		didSet { refresh() }
	}

	var sortOrder = [KeyPathComparator(\MentionRow.record.date, order: .reverse)] {
		didSet { refresh() }
	}

	@ObservationIgnored private let dependencies: MentionsDependencies

	init(dependencies: MentionsDependencies) {
		self.dependencies = dependencies
	}

	/// Changes whenever the kept mentions do.
	var revision: Int {
		dependencies.mentions.revision
	}

	var savingFailed: Bool {
		dependencies.mentions.savingFailed
	}

	/// The name of the server the list is narrowed to, or `nil` for all.
	var filteredServerName: String? {
		guard case let .server(identifier) = filter else { return nil }
		return servers.first { $0.id == identifier }?.name ?? ""
	}

	/// Whether there is anything ``clear()`` would remove.
	var canClear: Bool {
		dependencies.mentions.records.contains(where: isShown)
	}

	var selectedCopyItems: [String] {
		let selected = rows.filter { selection.contains($0.id) }
		return selected.isEmpty ? [] : [selected.map(\.copyText).joined(separator: "\n")]
	}

	/// Shows the mentions of `server`, or of every server for `nil`, with no
	/// search. What a command that opens the window asks for.
	func show(server: String?) {
		searchText = ""
		filter = server.map(MentionServerFilter.server) ?? .all
	}

	func refresh() {
		let records = dependencies.mentions.records
		servers = Self.servers(dependencies.servers(), namedBy: records)

		let query = ScrollbackSearchFields.folded(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
		rows = records
			.filter { isShown($0) && Self.matches($0, query: query) }
			.map { MentionRow(record: $0, conversationExists: dependencies.conversationExists($0)) }
			.sorted(using: sortOrder)
		selection.formIntersection(rows.map(\.id))
	}

	/// Removes the mentions of the server the list is narrowed to, or all of
	/// them. A search does not limit what is removed.
	func clear() {
		switch filter {
		case .all: dependencies.mentions.remove(.everything)
		case let .server(identifier): dependencies.mentions.remove(.server(identifier))
		}
		refresh()
	}

	/// Shows the message of a row in its conversation. The window stays open,
	/// because the list is there to move around the transcripts with.
	func open(rowWithID id: MentionRow.ID) async {
		guard let row = rows.first(where: { $0.id == id }) else { return }
		let outcome = await dependencies.reveal(row.record)
		revealFailure = outcome == .shown ? nil : outcome
	}

	private func isShown(_ record: MentionRecord) -> Bool {
		switch filter {
		case .all: true
		case let .server(identifier): record.serverIdentifier == identifier
		}
	}

	/// `query` is folded the way the fields are here.
	private static func matches(_ record: MentionRecord, query: String) -> Bool {
		query.isEmpty || [record.text, record.nickname, record.conversationName].contains {
			ScrollbackSearchFields.folded($0).contains(query)
		}
	}

	private static func servers(_ live: [MentionServer], namedBy records: [MentionRecord]) -> [MentionServer] {
		var servers = live
		var seen = Set(live.map(\.id))
		// Newest first, so a server that is gone goes by its last name.
		for record in records where seen.insert(record.serverIdentifier).inserted {
			servers.append(MentionServer(id: record.serverIdentifier, name: record.networkName))
		}
		return servers
	}
}
