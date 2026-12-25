// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** What the wire parser needs to know about the session a line arrived on.

 Reading a line asks the connection exactly five questions, and none of them
 changes while the line is being read, so they travel as one value: the parser
 is then a function of the line and the connection's advertised state, with no
 session to reach into. */
public nonisolated struct MessageParsingContext: Sendable {
	/// Whom a line with no prefix is attributed to.
	public var serverAddress = ""
	/// The longest nickname to read out of a sender prefix.
	public internal(set) var maximumNicknameLength = defaultHostmaskNicknameLength
	/// IRCv3 `batch` is negotiated, so a `batch` tag names a batch.
	public internal(set) var batchEnabled = false
	/// IRCv3 `server-time` is negotiated, so a `time` tag dates the line.
	public internal(set) var serverTimeEnabled = false
	/// The peer is a bouncer, which replays without opening a batch.
	public internal(set) var isKnownBouncer = false

	public nonisolated init(
		serverAddress: String = "",
		maximumNicknameLength: Int = defaultHostmaskNicknameLength,
		batchEnabled: Bool = false,
		serverTimeEnabled: Bool = false,
		isKnownBouncer: Bool = false
	) {
		self.serverAddress = serverAddress
		self.maximumNicknameLength = maximumNicknameLength
		self.batchEnabled = batchEnabled
		self.serverTimeEnabled = serverTimeEnabled
		self.isKnownBouncer = isKnownBouncer
	}

	/// A line read outside any session: the grammar and nothing else.
	public static let none = MessageParsingContext()
}

/** One line received from the server, parsed.

 A plain value: handlers take one and treat it as read-only because a copy is
 all they have, and the two places that rewrite a line assign to a `var` of
 their own. The one reference it keeps is `parentBatchMessage`, the batch that
 holds it — that has identity, so it stays a class. */
public nonisolated struct Message: Sendable {
	public var sender = Prefix.unnamed
	/// The wire command as the server spelled it, upper-cased by the parser for
	/// everything that is not a numeric.
	public private(set) var command = ""

	/// The command as this session's vocabulary names it, `nil` for a numeric or
	/// a verb the catalogue has no case for. Resolved where `command` is
	/// written, so a handler matches a case rather than a string literal.
	public private(set) var remoteCommand: RemoteCommand?
	public internal(set) var commandNumeric: UInt = 0
	public var params: [String] = []
	public var receivedAt = Date()
	public var isReplayed = false
	/// `true` when a negotiated `server-time` (or bouncer `t`) tag supplied
	/// `receivedAt`. The resume point a bouncer replays from is the newest
	/// such stamp, whether or not the line turned out to be replay.
	public internal(set) var hasServerTime = false
	public var isPrintOnlyMessage = false
	public var batchToken: String?
	public var messageTags: [String: String]? = [:]
	public var messageIdentifier: String?
	public internal(set) var senderAccount: String?
	public var parentBatchMessage: MessageBatch?

	public var senderNickname: String? {
		sender.nickname
	}

	public var senderHostmask: String? {
		sender.hostmask
	}

	public var sequence: String {
		if params.count < 2 {
			return sequence(0)
		}

		return sequence(1)
	}

	public init?(line: String, context: MessageParsingContext = .none) {
		guard let parsed = LineParser.parsedLine(fromLine: line) else {
			return nil
		}

		if let tagSection = parsed.messageTagSection {
			readExtensions(tagSection, context: context)
		}

		if let senderSection = parsed.senderSection {
			sender = Prefix.user(parsing: senderSection, maximumNicknameLength: context.maximumNicknameLength)
				?? .server(name: senderSection)
		} else {
			sender = .server(name: context.serverAddress)
		}

		setCommand(parsed.command)
		commandNumeric = parsed.commandNumeric
		params = parsed.parameters
	}

	/// Rewrites what the line says it is. Both spellings move together, so a
	/// handler matching on ``remoteCommand`` sees the rewrite.
	public mutating func rewrite(as command: RemoteCommand) {
		self.command = command.wireName
		remoteCommand = command
	}

	private mutating func setCommand(_ wireName: String) {
		command = wireName
		remoteCommand = RemoteCommand(wireName: wireName)
	}

	public func param(at index: UInt) -> String {
		let index = Int(index)

		if index < params.count {
			return params[index]
		}

		return ""
	}

	public func sequence(_ index: UInt) -> String {
		let start = Int(index)
		guard start < params.count else {
			return ""
		}

		return params[start...].joined(separator: " ")
	}

	/** The message tags, and the two things they say about the line itself.

	 Which batch the named token belongs to is the session's answer, not the
	 line's, so it is resolved by the caller: `isReplayed` is what the timestamp
	 alone makes it, and a replay batch adds to it there. */
	private mutating func readExtensions(_ extensionInfo: String, context: MessageParsingContext) {
		let parsedTags = MessageTagParser.parsedTags(fromSection: extensionInfo)

		messageTags = parsedTags.tags
		messageIdentifier = parsedTags.messageIdentifier
		senderAccount = parsedTags.senderAccount

		if context.batchEnabled,
		   let batchToken = parsedTags.tags["batch"],
		   batchToken.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" })
		{
			self.batchToken = batchToken
		}

		guard context.serverTimeEnabled,
		      let dateString = parsedTags.tags["time"] ?? parsedTags.tags["t"],
		      let dateObject = serverTimeDate(from: dateString)
		else {
			return
		}

		let arrivedAt = receivedAt
		receivedAt = dateObject
		hasServerTime = true
		isReplayed = messageIsReplayed(
			serverTime: dateObject,
			arrivedAt: arrivedAt,
			inReplayBatch: false,
			isKnownBouncer: context.isKnownBouncer
		)
	}
}
