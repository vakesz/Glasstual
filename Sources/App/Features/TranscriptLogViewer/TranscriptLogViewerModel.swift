// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// A request for the log text to scroll to a line. The serial makes asking for
/// the same line twice a new request, so stepping onto a match already on
/// screen still moves the view.
struct TranscriptLogScrollRequest: Equatable {
	let lineID: Int
	let serial: Int
}

/** What the transcript log window is showing: the logs under the folder, the
 one chosen, as much of it as has been read, and a search through it.

 Reading and searching run in ``TranscriptLogLibrary`` off the main actor; this
 holds the results. A log is read from its end, a chunk at a time, because the
 newest lines are what is wanted and a year of a busy channel is not something
 to hold whole. */
@Observable
final class TranscriptLogViewerModel {
	enum Phase: Equatable {
		/// No transcript folder has been chosen, or it cannot be reached.
		case noFolder
		case loading
		case ready
	}

	private(set) var phase: Phase = .loading
	private(set) var servers: [TranscriptLogServer] = []
	private(set) var selectedConversationID: String?
	private(set) var selectedDay: TranscriptDay?

	private(set) var lines: [TranscriptLogLine] = []
	private(set) var startOffset = 0
	private(set) var isLoadingLog = false
	private(set) var logCouldNotBeRead = false

	var searchText = ""
	private(set) var matchOffsets: [Int] = []
	private(set) var matchesAreTruncated = false
	private(set) var currentMatchIndex: Int?
	private(set) var scrollRequest: TranscriptLogScrollRequest?

	@ObservationIgnored private let rootProvider: () -> URL?
	@ObservationIgnored private var library: TranscriptLogLibrary?
	@ObservationIgnored private var scrollSerial = 0
	/// Which log is open. A read that began for an earlier one has nothing to
	/// add and no failure to report.
	@ObservationIgnored private var logSerial = 0
	@ObservationIgnored private var refreshSerial = 0
	@ObservationIgnored private var searchSerial = 0

	/// - Parameter rootProvider: The transcript folder as it is now. Read on each
	///   refresh, because the user can choose another folder while the window is
	///   open.
	init(rootProvider: @escaping () -> URL? = { ApplicationPaths.transcriptFolderURL }) {
		self.rootProvider = rootProvider
	}

	var selectedConversation: TranscriptLogConversation? {
		guard let selectedConversationID else { return nil }
		return servers.lazy.flatMap(\.conversations).first { $0.id == selectedConversationID }
	}

	/// The file being read, or `nil` while nothing is chosen.
	var selectedFile: URL? {
		guard let day = selectedDay else { return nil }
		return selectedConversation?.file(for: day)
	}

	var hasEarlierLines: Bool {
		startOffset > 0
	}

	/// What Show in Finder selects: the log, else its folder, else the root.
	var revealURL: URL? {
		selectedFile ?? selectedConversation?.directory ?? rootProvider()
	}

	var hasMatches: Bool {
		matchOffsets.isEmpty == false
	}

	/// The line the current match is on.
	var currentMatchOffset: Int? {
		currentMatchIndex.map { matchOffsets[$0] }
	}

	/// Reads the folder again, keeping the selection where it still exists, and
	/// with it the open log, which may have grown.
	func refresh() async {
		refreshSerial += 1
		let serial = refreshSerial
		guard let root = rootProvider() else {
			library = nil
			servers = []
			clearLog()
			phase = .noFolder
			return
		}

		let library = TranscriptLogLibrary(root: root)
		self.library = library
		if servers.isEmpty {
			phase = .loading
		}
		let found = await library.index()
		guard serial == refreshSerial else { return }
		servers = found
		phase = .ready

		guard let conversation = selectedConversation else {
			selectedConversationID = nil
			selectedDay = nil
			clearLog()
			return
		}
		if let selectedDay, conversation.days.contains(selectedDay) == false {
			self.selectedDay = conversation.days.first
		}
		await loadSelectedLog()
		guard serial == refreshSerial else { return }
		await search()
	}

	func selectConversation(id: String?) {
		guard id != selectedConversationID else { return }
		selectedConversationID = id
		selectedDay = selectedConversation?.days.first
		clearLog()
	}

	func selectDay(_ day: TranscriptDay?) {
		guard day != selectedDay else { return }
		selectedDay = day
		clearLog()
	}

	/// Reads the end of the chosen log, replacing what was showing.
	func loadSelectedLog() async {
		clearLog()
		guard let library, let url = selectedFile else { return }

		await readLog { serial in
			let chunk = try await library.readChunk(of: url)
			guard serial == self.logSerial else { return }
			self.lines = chunk.lines
			self.startOffset = chunk.startOffset
		}
	}

	/// Runs one read of the open log. `read` gets the serial it belongs to and
	/// applies nothing once that has moved on; neither does a failure.
	private func readLog(_ read: (_ serial: Int) async throws -> Void) async {
		let serial = logSerial
		isLoadingLog = true
		defer {
			if serial == logSerial {
				isLoadingLog = false
			}
		}
		do {
			try await read(serial)
		} catch is CancellationError {
			// The read was given up, which says nothing about the file.
		} catch {
			guard serial == logSerial else { return }
			logCouldNotBeRead = true
		}
	}

	/// Reads the chunk before the first line showing and puts it in front.
	func loadEarlier() async {
		await loadEarlier(reachingBack: nil)
	}

	private func loadEarlier(reachingBack target: Int?) async {
		guard let library, let url = selectedFile, hasEarlierLines, isLoadingLog == false else { return }

		await readLog { serial in
			let chunk = try await library.readChunk(of: url, before: self.startOffset, reachingBack: target)
			guard serial == self.logSerial, chunk.startOffset < self.startOffset else { return }
			self.lines = chunk.lines + self.lines
			self.startOffset = chunk.startOffset
		}
	}

	/// Searches the whole file, not only what is loaded, and moves to the match
	/// nearest the end, which is the newest.
	func search() async {
		clearMatches()
		let serial = searchSerial
		let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard query.isEmpty == false, let library, let url = selectedFile else { return }

		do {
			let result = try await library.search(query, in: url)
			guard serial == searchSerial, query == searchText.trimmingCharacters(in: .whitespacesAndNewlines) else {
				return
			}
			matchOffsets = result.offsets
			matchesAreTruncated = result.isTruncated
			if result.offsets.isEmpty == false {
				await moveToMatch(result.offsets.count - 1)
			}
		} catch {
			/* A cancelled search is replaced by the next one; one that failed to
			 read leaves no matches, and the log itself reports its own failure. */
		}
	}

	/// Steps forward, wrapping at the end; from the first match when none is
	/// current, as after one that could not be reached.
	func nextMatch() async {
		guard hasMatches else { return }
		await moveToMatch(currentMatchIndex.map { ($0 + 1) % matchOffsets.count } ?? 0)
	}

	/// Steps back, wrapping at the start; from the last match when none is
	/// current.
	func previousMatch() async {
		guard hasMatches else { return }
		await moveToMatch(((currentMatchIndex ?? 0) + matchOffsets.count - 1) % matchOffsets.count)
	}

	private func moveToMatch(_ index: Int) async {
		guard matchOffsets.indices.contains(index) else { return }
		let previousIndex = currentMatchIndex
		currentMatchIndex = index
		let offset = matchOffsets[index]
		/* One read reaches back a bounded distance, so a match further than that
		 takes several. A read that moves nothing, because another is under way
		 or the file could not be read, ends the attempt. */
		while offset < startOffset, hasEarlierLines {
			let before = startOffset
			let search = searchSerial
			await loadEarlier(reachingBack: offset)
			// Another log, search or step took over while this one was reading.
			guard search == searchSerial, currentMatchIndex == index else { return }
			guard startOffset < before else { break }
		}
		guard offset >= startOffset else {
			/* The match is not on screen, so the counter keeps naming the one
			 that is, and stepping again retries this one. */
			currentMatchIndex = previousIndex
			return
		}
		scrollSerial += 1
		scrollRequest = TranscriptLogScrollRequest(lineID: offset, serial: scrollSerial)
	}

	private func clearLog() {
		logSerial += 1
		isLoadingLog = false
		lines = []
		startOffset = 0
		logCouldNotBeRead = false
		clearMatches()
		scrollRequest = nil
	}

	private func clearMatches() {
		searchSerial += 1
		matchOffsets = []
		matchesAreTruncated = false
		currentMatchIndex = nil
	}
}
