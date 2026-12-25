// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** Whether unsent text may be written to disk.

 The rule is stricter than the one for input history, which lives in memory:
 a command can carry a password in ways no list knows, a script's own commands
 included, so none is stored. Neither is anything said to a service. */
enum DraftEligibility {
	/** Whether a draft may be stored where it is now.

	 A private reply may not. Its recipient is only a nickname, which can be
	 somebody else's at the next launch, and its text alone would come back as
	 a message to the whole channel. */
	static func mayStore(_ draft: InputDraft, in conversation: Conversation) -> Bool {
		draft.text.isNeverStored == false
			&& draft.reply?.privateRecipient == nil
			&& mustNeverStore(draft.text.string, reply: draft.reply, in: conversation) == false
			&& isStorable(draft.text.string)
	}

	/** Whether text that is here now may not be stored anywhere, whatever
	 becomes of it.

	 What was said to a service is a secret after it is carried to a channel as
	 well, and so is the password left when the command before it is erased. */
	static func mustNeverStore(_ text: String, reply: InputReply?, in item: ChatItem?) -> Bool {
		if let item, isUnstorablePlace(item) {
			return true
		}
		if let nickname = reply?.nickname, isService(nickname) {
			return true
		}

		return LocalCommand.inputCarriesSecret(text) || lines(of: text).contains { line in
			(isCommand(line) && line.split(whereSeparator: { $0.isWhitespace || $0 == "," }).contains(where: namesService))
				|| WireRedaction.redactedServiceMessage(String(line), sentTo: item?.name) != line
		}
	}

	/// Text that says something, with no command in it.
	private static func isStorable(_ text: String) -> Bool {
		text.contains { $0.isWhitespace == false } && lines(of: text).contains(where: isCommand) == false
	}

	/// The server console, a direct (DCC) chat and a conversation with a service.
	private static func isUnstorablePlace(_ item: ChatItem) -> Bool {
		guard let conversation = item as? Conversation else { return true }

		return switch conversation.type {
		case .channel: false
		case .direct: isService(conversation.name)
		case .console, .directChat: true
		}
	}

	private static func lines(of text: String) -> [Substring] {
		text.split(whereSeparator: \.isNewline)
	}

	/// One word of a command: the service it is for, or a service's own command.
	private static func namesService(_ word: Substring) -> Bool {
		let name = String(word.drop { $0 == "/" })
		return isService(name) || WireRedaction.serviceName(forCommand: name) != nil
	}

	/// A second slash escapes the first and makes the line a message.
	private static func isCommand(_ line: Substring) -> Bool {
		let trimmed = line.drop { $0.isWhitespace }
		return trimmed.hasPrefix("/") && trimmed.hasPrefix("//") == false
	}

	/// ZNC's modules take passwords too, and no person's nickname can start
	/// the way theirs do. The name alone decides: the text may be stored before
	/// the connection has shown that a bouncer is behind it.
	private static func isService(_ nickname: String) -> Bool {
		WireRedaction.targetLooksLikeService(nickname) || nickname.hasPrefix(ServerQuirks.ZNC.modulePrefix)
	}
}

private extension InputReply {
	/// Whom the reply answers, when that is known.
	var nickname: String? {
		switch self {
		case let .message(_, nickname, _): nickname
		case let .privately(recipient, _, _): recipient
		}
	}
}
