// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** One message that mentioned the reader, as the Mentions list keeps it.

 The names are the ones in use when the message arrived, so a row can be read
 after its conversation or its server is gone. */
nonisolated struct MentionRecord: Codable, Equatable, Identifiable, Sendable {
	/// The longest text one record keeps, in Unicode scalars, which bounds the
	/// size of the file whatever a message is made of.
	static let maximumTextLength = 2000

	let lineIdentifier: String
	let messageIdentifier: String?
	let serverIdentifier: String
	let conversationIdentifier: String
	let networkName: String
	let conversationName: String
	let nickname: String
	let text: String
	let date: Date

	/// The names the fields carry in the saved file.
	enum CodingKeys: String, CodingKey, CaseIterable {
		case lineIdentifier
		case messageIdentifier
		case serverIdentifier
		case conversationIdentifier
		case networkName
		case conversationName
		case nickname
		case text
		case date
	}

	var id: String {
		conversationIdentifier + ":" + lineIdentifier
	}

	/// Whether both came from one conversation. A private conversation that was
	/// closed and opened again has a new identifier and the same name.
	func isInConversation(identifier: String, name: String, server: String) -> Bool {
		serverIdentifier == server
			&& (conversationIdentifier == identifier || conversationName.caseInsensitiveCompare(name) == .orderedSame)
	}

	/// Whether both are the same message, so that a server replaying it does not
	/// list it twice.
	func isSameMessage(as other: Self) -> Bool {
		if id == other.id {
			return true
		}
		guard let messageIdentifier, messageIdentifier.isEmpty == false else { return false }
		return MessageIdentifierKey.equal(messageIdentifier, other.messageIdentifier)
			&& isInConversation(
				identifier: other.conversationIdentifier, name: other.conversationName, server: other.serverIdentifier
			)
	}
}

extension MentionRecord {
	@MainActor
	init(line: ChatLine, in conversation: Conversation, on session: ServerSession) {
		let nickname = line.nickname ?? ""
		let text = Self.readableText(of: line.messageBody)
		self.init(
			lineIdentifier: line.uniqueIdentifier,
			messageIdentifier: line.messageIdentifier,
			serverIdentifier: session.uniqueIdentifier,
			conversationIdentifier: conversation.uniqueIdentifier,
			networkName: session.networkNameAlt,
			conversationName: conversation.name,
			nickname: nickname,
			text: String((line.lineType == .action ? "\(nickname) \(text)" : text).unicodeScalars.prefix(Self.maximumTextLength)),
			date: line.receivedAt
		)
	}

	/** The message without its formatting, on one line.

	 Text drawn in the color of its own background is a spoiler. The transcript
	 hides it until it is selected, and without its colors it would be in plain
	 sight, so blocks stand in for it. */
	nonisolated static func readableText(of body: String) -> String { // nonisolated: pure
		let parsed = FormattingParser.parse(body)
		var text = ""
		parsed.enumerateAttributes(in: NSRange(location: 0, length: parsed.length)) { attributes, range, _ in
			let run = (parsed.string as NSString).substring(with: range)
			text += isConcealed(attributes) ? String(run.map { $0.isWhitespace ? $0 : "█" }) : run
		}
		return text
	}

	private nonisolated static func isConcealed(_ attributes: [NSAttributedString.Key: Any]) -> Bool { // nonisolated: pure
		let foreground = attributes[IRCFormattingAttribute.foregroundColor]
		let background = attributes[IRCFormattingAttribute.backgroundColor]
		if let foreground = foreground as? NSNumber, let background = background as? NSNumber {
			return foreground == background
		}
		if let foreground = foreground as? MircColorChannels, let background = background as? MircColorChannels {
			return foreground == background
		}
		return false
	}
}

/// What takes mentions out of the list, and which ones it takes.
nonisolated enum MentionRemoval: Equatable, Sendable {
	case message(identifier: String, server: String)
	case conversation(identifier: String, name: String, server: String)
	case server(String)
	case everything

	func covers(_ record: MentionRecord) -> Bool {
		switch self {
		case let .message(identifier, server):
			record.serverIdentifier == server && MessageIdentifierKey.equal(record.messageIdentifier, identifier)
		case let .conversation(identifier, name, server):
			record.isInConversation(identifier: identifier, name: name, server: server)
		case let .server(server):
			record.serverIdentifier == server
		case .everything:
			true
		}
	}
}
