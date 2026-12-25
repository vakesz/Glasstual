// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// The message the reader is replying to, until the input field sends the reply.
struct PendingReplies {
	/// Set by the input field when the user replies to a message.
	var nextMessage: String?

	mutating func takeForMessage() -> String? {
		defer { nextMessage = nil }
		return nextMessage
	}
}
