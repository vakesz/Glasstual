// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The pure half of the initial history render: how a fetch outcome reads, which
 stored rows reuse a replayed line, and the page the two make together. */
nonisolated enum TranscriptHistoryMerge {
	struct Fetched: Sendable {
		var entries: [ScrollbackEntry]
		var failure: ScrollbackFetchFailure?
		var succeeded: Bool
	}

	/// How each stored row is drawn: from the line already rendered during the
	/// replay, or fresh.
	enum Slot: Sendable, Equatable {
		case replayed(lineNumber: String)
		case fresh
	}

	nonisolated static func fetched(_ outcome: ScrollbackFetchOutcome) -> Fetched { // nonisolated: pure
		switch outcome {
		case let .page(entries):
			Fetched(entries: entries, failure: nil, succeeded: true)
		case let .failed(reason):
			Fetched(entries: [], failure: reason, succeeded: false)
		case .cancelled:
			Fetched(entries: [], failure: nil, succeeded: false)
		}
	}

	/// Assigns each identifier, in row order, to the replayed line carrying it
	/// when that line has not been claimed yet. A repeated identifier is fresh.
	/// Returns the slots and the replayed line numbers that were claimed.
	nonisolated static func assign( // nonisolated: pure
		identifiers: [String], replayedLineNumbers: Set<String>
	) -> (slots: [Slot], consumed: Set<String>) {
		var consumed = Set<String>()
		let slots = identifiers.map { identifier -> Slot in
			if replayedLineNumbers.contains(identifier), consumed.insert(identifier).inserted {
				.replayed(lineNumber: identifier)
			} else {
				.fresh
			}
		}
		return (slots, consumed)
	}

	/** Renders the stored rows of `outcome`, oldest first, followed by the
	 replayed lines the store does not have.

	 A stored row that was already rendered keeps that rendering, and takes the
	 cursor history is paged from. */
	nonisolated static func render( // nonisolated: pure
		_ outcome: ScrollbackFetchOutcome,
		replaying replayedResults: [TranscriptRenderResult],
		context: TranscriptRenderContext
	) -> TranscriptHistoryRenderOutput {
		let fetched = fetched(outcome)
		let rows = Array(fetched.entries.reversed())
		let decoded = ScrollbackSession.decode(rows)
		let renderedReplay = Dictionary(uniqueKeysWithValues: replayedResults.map { ($0.lineNumber, $0) })
		let chatLines = rows.compactMap { row in ChatLine(entry: row).map { (row, $0) } }
		let assignment = assign(
			identifiers: chatLines.map(\.1.uniqueIdentifier),
			replayedLineNumbers: Set(renderedReplay.keys)
		)
		var slots: [TranscriptRenderResult?] = []
		var freshSnapshots: [ChatLineSnapshot] = []
		var freshSlots: [Int] = []
		for ((row, line), slot) in zip(chatLines, assignment.slots) {
			if case let .replayed(lineNumber) = slot, var replayed = renderedReplay[lineNumber] {
				replayed.transcriptLine.historyCursor = row.cursor
				slots.append(replayed)
			} else {
				freshSlots.append(slots.count)
				freshSnapshots.append(ChatLineSnapshot(line, in: context, historyCursor: row.cursor))
				slots.append(nil)
			}
		}
		if freshSnapshots.isEmpty == false {
			for (slot, rendered) in zip(freshSlots, TranscriptController.renderJob(freshSnapshots, context: context)) {
				slots[slot] = rendered
			}
		}
		var results = slots.compactMap(\.self)
		results += replayedResults.filter { !assignment.consumed.contains($0.lineNumber) }
		return TranscriptHistoryRenderOutput(
			scrollbackLines: decoded.lines,
			results: results,
			fetchSucceeded: fetched.succeeded && decoded.isWholePage,
			failure: decoded.isWholePage ? fetched.failure : .invalidEntry
		)
	}
}
