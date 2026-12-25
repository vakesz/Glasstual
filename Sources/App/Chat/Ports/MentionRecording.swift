// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Keeps the list of messages that mentioned the reader.

 The transcript reports a mention once its line has rendered, which is when it
 is known to be one. The session reports what takes mentions away: a message
 deleted on the server, and a conversation or a server that is deleted or whose
 history is cleared. A report names the message or the conversation rather than
 a line on screen, so it applies to a mention nothing is showing. */
@MainActor
protocol MentionRecording: AnyObject {
	func recordMention(_ line: ChatLine, in conversation: Conversation)
	/// The message was deleted on the server. It is looked for in every
	/// conversation of `session`: the one it was sent in may not be open.
	func forgetMention(ofMessage identifier: String, on session: ServerSession)
	func forgetMentions(in conversation: Conversation)
	func forgetMentions(on session: ServerSession)
}
