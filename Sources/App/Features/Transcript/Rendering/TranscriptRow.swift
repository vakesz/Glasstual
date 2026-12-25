// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

nonisolated struct TranscriptTextTraits: OptionSet, Equatable, Sendable {
	let rawValue: UInt8

	static let bold = Self(rawValue: 1 << 0)
	static let italic = Self(rawValue: 1 << 1)
	static let monospace = Self(rawValue: 1 << 2)
	static let strikethrough = Self(rawValue: 1 << 3)
	static let underline = Self(rawValue: 1 << 4)
	static let highlighted = Self(rawValue: 1 << 5)
	/// The run's foreground and background swap. Display only: the text keeps
	/// the colours it names.
	static let reverse = Self(rawValue: 1 << 6)
}

nonisolated enum TranscriptRunColor: Equatable, Sendable {
	case palette(Int)
	case rgb(TranscriptThemeColor)
}

nonisolated enum TranscriptRunAction: Equatable, Sendable {
	case link(URL)
	case channel(String)
	case nickname(String)
}

nonisolated struct TranscriptTextRun: Equatable, Sendable {
	var text: String
	var traits: TranscriptTextTraits = []
	var foreground: TranscriptRunColor?
	var background: TranscriptRunColor?
	var action: TranscriptRunAction?
}

nonisolated struct TranscriptBody: Equatable, Sendable {
	var plainText = ""
	var runs: [TranscriptTextRun] = []
	var links: [LinkParserResult] = []
	var mentionedNicknames: [String] = []
	var isHighlight = false
}

nonisolated enum TranscriptMarker: Equatable, Sendable {
	case date(String)
	case currentSession(String)
	case unread(String)
}

/// One complete native transcript row. It is independent of AppKit so render
/// jobs can build it concurrently and the view can restyle it without parsing
/// source text or markup again.
nonisolated struct TranscriptRow: Equatable, Sendable {
	var lineNumber: String
	var receivedAt: Date
	var nickname: String?
	var memberType: ChatLineMemberKind
	var lineType: ChatLineKind
	var messageIdentifier: String?
	var replyToMessageIdentifier: String?
	var deliveryState: ChatLineDeliveryState
	var deliveryFailureReason: String?
	var reactions: ReactionsByEmoji
	var markers: [TranscriptMarker]
	var body: TranscriptBody
	/// When the people in `reactions`, and those who took theirs back, did so,
	/// as the stored line had it. See ``MessageReactions``.
	var reactionChangeDates: MessageReactions.ChangeDates = [:]
	var modeSymbol = ""
	var historyCursor: ScrollbackRowCursor?
	var serverTimestamp: Date?
	/// The `@#channel` target of a message only some members received.
	var statusMessageTarget: String?
	/// How a private message that belongs to a channel is labelled.
	var privateContext: ChatLinePrivateContext?
	/// Whether the row goes under the name and time of the message above it.
	/// Settled where rows become neighbours, as the date markers are.
	var continuesGroup = false
	/// The XDCC pack the line offers, found when the line is rendered. The line
	/// is never acted on, only offered to the reader to request.
	var xdccPack: XDCCPackReference?

	/** Whether `identifier` names this row.

	 A row restored from storage answers to two identifiers: the line number it
	 was printed with, and the identifier of the history row it came back from.
	 Everything that looks a row up by number — jumping, marking, delivery and
	 duplicate checks — has to accept both, so it asks here. */
	func matches(identifier: String) -> Bool {
		lineNumber == identifier || historyCursor?.lineIdentifier == identifier
	}

	/// Both of them, for the set the transcript answers duplicate questions from.
	var identifiers: [String] {
		[lineNumber, historyCursor?.lineIdentifier].compactMap(\.self)
	}

	/// Whether the row can be news to the reader: somebody else said it.
	var countsAsUnread: Bool {
		lineType.isConversation && memberType != .localUser
	}

	/// Whether a message drawn directly below `previous` goes under the same
	/// name and time: the same person, saying the same kind of thing to the
	/// same people, soon after.
	func continues(_ previous: Self) -> Bool {
		guard let nickname, nickname.isEmpty == false, nickname == previous.nickname,
		      [lineType, previous.lineType].allSatisfy({ $0 == .privateMessage || $0 == .redacted })
		else { return false }
		return memberType == previous.memberType && modeSymbol == previous.modeSymbol
			&& statusMessageTarget == previous.statusMessageTarget && privateContext == previous.privateContext
			&& (0 ... TranscriptMetrics.bubbleGroupInterval).contains(receivedAt.timeIntervalSince(previous.receivedAt))
	}

	/** Replaces the message with the placeholder a deleted one is drawn as.

	 Its place, time, sender and identifiers stay: only what a reader could read
	 goes, so a conversation does not close up around the gap and a reply to the
	 message still has something to point at. */
	mutating func redact(placeholder: String) {
		lineType = .redacted
		reactions = [:]
		reactionChangeDates = [:]
		xdccPack = nil
		body = TranscriptBody(
			plainText: placeholder,
			runs: [TranscriptTextRun(text: placeholder, traits: .italic)]
		)
	}

	/** Gives the row the date marker `caption`, or none, and answers whether
	 that changed it. The marker is drawn last, directly above the line: an
	 unread or session boundary on the same line stays above the date. */
	@discardableResult
	mutating func setDateMarker(_ caption: String?) -> Bool {
		var updated = markers.filter { marker in
			if case .date = marker {
				false
			} else {
				true
			}
		}
		if let caption {
			updated.append(.date(caption))
		}
		guard updated != markers else { return false }
		markers = updated
		return true
	}

	mutating func mergeReactions(_ delta: ReactionsByEmoji) {
		reactions = MessageReactions.merging(delta, into: reactions)
	}

	/// The timestamp and sender the row is drawn with. Main-actor because the
	/// nickname format is applied by the same presentation code a printed line
	/// uses, which reads the theme on this actor.
	@MainActor
	func header(using theme: TranscriptTheme) -> (timestamp: String, nickname: String) {
		let timestamp = DateFormatting.timestamp(receivedAt, format: theme.timestampFormat) ?? ""
		guard let wireNickname = nickname else { return (timestamp, "") }
		/* A name is wire text like a message body, and is held to one line the
		 same way. */
		let nickname = ControlCharacterDisposition.singleLine(wireNickname)
		let formattedNickname: String = switch lineType {
		case .action: String(format: ChatLineFormat.actionNickname, nickname)
		case .notice: String(format: ChatLineFormat.noticeNickname, nickname)
		default:
			NicknameFormat.apply(
				nickname, modeSymbol: modeSymbol,
				format: theme.nicknameFormat.isEmpty ? TranscriptTheme.lines.nicknameFormat : theme.nicknameFormat
			)
		}
		let sender = formattedNickname.trimmingCharacters(in: .whitespacesAndNewlines)
		if let privateContext {
			return (timestamp, privateContext.sender(sender))
		}
		guard let statusMessageTarget else { return (timestamp, sender) }
		return (timestamp, ChatLineFormat.statusMessageSender(
			sender, target: ControlCharacterDisposition.singleLine(statusMessageTarget)
		))
	}
}

nonisolated struct TranscriptInlineImage: Equatable, Sendable {
	var lineNumber: String
	var linkIdentifier: String
	var sourceURL: URL
	var imageData: Data
}

extension TranscriptMarker {
	var selectionSegment: String {
		switch self {
		case .date: "marker-date"
		case .currentSession: "marker-session"
		case .unread: "marker-unread"
		}
	}

	var isUnread: Bool {
		if case .unread = self {
			true
		} else {
			false
		}
	}
}

/** The reaction one chip in a message's details stands for.

 It is the attribute's value itself. The text storage is in-process state that
 is never archived, so a run carries the value it means rather than a delimited
 string that has to be spelled one way and parsed back the other.

 `Hashable`, because the value is boxed into an `NSAttributedString` attribute:
 the storage coalesces and compares runs through `-isEqual:` and `-hash`, and a
 Swift value that is only `Equatable` is hashed by the runtime's fallback --
 which warns on first use and collides every value of the type into one bucket.
 ``TranscriptAction`` is stored the same way and conforms for the same reason. */
struct TranscriptReactionTarget: Hashable {
	let messageIdentifier: String
	let emoji: String
	/// Whether the reader is among those who reacted, so that a click takes the
	/// reaction back rather than adding it.
	var includesReader = false
}

/// What a run of transcript text stands for when it is clicked: a member's
/// name or a channel's. Like ``TranscriptReactionTarget`` it is the attribute
/// value itself, and `Hashable` for the same reason.
enum TranscriptAction: Hashable {
	case nickname(String)
	case channel(String)
}
