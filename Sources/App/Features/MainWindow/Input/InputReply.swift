// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// What the message being typed answers. No reply is `nil`.
nonisolated enum InputReply: Equatable, Sendable {
	/// A reply in public, quoting a message.
	case message(identifier: String, nickname: String?, excerpt: String?)
	/// A reply sent to one member from the channel the draft is in
	/// (channel-context), quoting a message when there is one to quote.
	case privately(to: String, messageIdentifier: String?, excerpt: String?)

	/// The message the server is told this one answers.
	var messageIdentifier: String? {
		switch self {
		case let .message(identifier, _, _): identifier
		case let .privately(_, messageIdentifier, _): messageIdentifier
		}
	}

	/// The quoted message's text, when it has any.
	var excerpt: String? {
		let excerpt = switch self {
		case let .message(_, _, excerpt), let .privately(_, _, excerpt): excerpt
		}
		return excerpt?.isEmpty == false ? excerpt : nil
	}

	/// The one member the message goes to, or `nil` for a reply in public.
	var privateRecipient: String? {
		switch self {
		case .message: nil
		case let .privately(recipient, _, _): recipient
		}
	}
}
