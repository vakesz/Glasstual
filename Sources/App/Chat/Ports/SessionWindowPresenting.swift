// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The sheets and windows that are about one connection or one channel, as the
 protocol layer sees them: it reports what arrived and what went away, and the
 receiver knows which of them that concerns. Absent in tests that need none. */
@MainActor
protocol SessionWindowPresenting: AnyObject {
	/// Closes every sheet and window that is open on this session's behalf.
	func closeSheets(for session: ServerSession)
	/// Dismisses whatever is scoped to a conversation that is going away. The
	/// protocol layer knows the conversation is gone; what was hanging off it is
	/// the window layer's business.
	func closeSheets(forConversationId conversationId: String)

	// MARK: Channel mask lists

	/** A `+b`/`+e`/`+I`/`+q` list entry arrived from the server.

	 The connection, the channel and the mode letter all travel with the mask
	 because a window is open on one list of one channel: this seam is shared
	 with the transcript and is one object for every connection, so an entry
	 routed to whichever list happened to be frontmost put another channel's bans
	 in it. The receiver answers `false` for an entry that is not its own, and the
	 protocol layer prints it into the transcript instead.

	 `true` when a window is showing that list and took the entry, in which case
	 the protocol layer does not also print it. */
	func maskListEntryReceived(
		for session: ServerSession,
		inChannelNamed channelName: String,
		modeSymbol: String,
		mask: String,
		setBy author: String?,
		creationDate date: Date?
	) -> Bool
	/// The end of such a list. `true` when a window showing that list took it.
	func maskListFinished(for session: ServerSession, inChannelNamed channelName: String, modeSymbol: String) -> Bool
	/// The server refused a change to a channel's access list, with the numeric
	/// it answered and its text. `true` when the open list for that channel took
	/// it, in which case the protocol layer does not also print it.
	func maskListChangeRefused(
		for session: ServerSession,
		inChannelNamed channelName: String,
		numeric: UInt,
		text: String
	) -> Bool

	// MARK: Highlights

	/// Offers a freshly logged highlight to a highlight list that happens to be
	/// open for the same session, so the list does not have to be reopened to
	/// show it. A no-op when none is open.
	func highlightWasLogged(_ entry: HighlightRecord)
}
