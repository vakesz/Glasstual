// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("Playback classification")
struct JoinBurstPolicyTests {
	@Test(
		"Only explicit history is excluded on ordinary servers",
		arguments: [0.0, 1.0, 10.0, 60.0] as [TimeInterval], [(false, false), (false, true), (true, false), (true, true)]
	)
	func ordinaryServerPlayback(elapsed: TimeInterval, flags: (hasTime: Bool, replayed: Bool)) {
		let (hasTime, replayed) = flags
		let joined = Date(timeIntervalSince1970: 1_700_000_000)
		#expect(JoinBurstPolicy.isJoinBurstLine(
			joinedAt: joined, now: joined.addingTimeInterval(elapsed), isReplayed: replayed,
			hasServerTime: hasTime, receivedAt: joined.addingTimeInterval(-300)
		) == replayed)
	}

	@Test("History does not need a JOIN timestamp")
	func historyWithoutJoin() {
		#expect(JoinBurstPolicy.isJoinBurstLine(joinedAt: nil, now: Date(), isReplayed: true,
		                                        hasServerTime: false, receivedAt: Date()))
	}

	@Test("Legacy ZNC replay requires a timestamp", arguments: [false, true])
	func legacyBouncerRequiresTimestamp(hasTime: Bool) {
		let joined = Date()
		#expect(JoinBurstPolicy.isJoinBurstLine(
			joinedAt: joined, now: joined.addingTimeInterval(1), isReplayed: false,
			hasServerTime: hasTime, receivedAt: joined.addingTimeInterval(-5), isKnownBouncer: true
		) == hasTime)
	}
}

/** What the server says has been read is the only thing that survives the
 suppressed burst, so the comparison against the marker has to include the
 marker itself: a line at the marker is the last line the user read. */
@MainActor
@Suite("Read marker line policy")
struct ConversationReadMarkerTests {
	private let marker = Date(timeIntervalSince1970: 1_700_000_000)

	/// Asks a session whether a line stamped `receivedAt` arrives already seen,
	/// with `marker` standing for what the server last reported as read.
	private func lineIsRead(receivedAt: Date, marker: Date?, hasServerTime: Bool = true) throws -> Bool {
		let session = TestServerSession(configDictionary: ["nickname": "me"])
		let channel = try #require(session.findConversationOrCreate("#channel"))

		if let marker {
			let timestamp = ISO8601Timestamp.string(from: marker)
			try session.readMarkers.receive(#require(
				Message(line: ":irc.example.net MARKREAD #channel timestamp=\(timestamp)", on: session)
			))
			try #require(session.readMarkers.sentDate(for: channel) == marker)
		}

		var message = try #require(Message(line: ":a!u@h PRIVMSG #channel :hello", on: session))

		message.receivedAt = receivedAt
		message.hasServerTime = hasServerTime

		return session.lineArrivedAlreadySeen(message, in: channel)
	}

	/// A line without server time is stamped by the local clock, which cannot
	/// be compared with a server timestamp: a clock running behind read every
	/// live line as older than the marker.
	@Test("A server-stamped line at or before the marker is read", arguments: [
		(offset: 0.0, hasMarker: false, hasServerTime: true, isRead: false),
		(offset: -1.0, hasMarker: true, hasServerTime: true, isRead: true),
		(offset: 0.0, hasMarker: true, hasServerTime: true, isRead: true),
		(offset: 0.001, hasMarker: true, hasServerTime: true, isRead: false),
		(offset: -60.0, hasMarker: true, hasServerTime: false, isRead: false),
	])
	func linesAreReadUpToTheMarker(
		offset: TimeInterval,
		hasMarker: Bool,
		hasServerTime: Bool,
		isRead: Bool
	) throws {
		let actual = try lineIsRead(
			receivedAt: marker.addingTimeInterval(offset),
			marker: hasMarker ? marker : nil,
			hasServerTime: hasServerTime
		)

		#expect(actual == isRead)
	}

	/// The marker is sent at a line's time, so only a line the server stamped
	/// may place it.
	@Test("Only a conversation line the server delivered places the read marker", arguments: [
		(lineType: ChatLineKind.privateMessage, serverTimestamp: Date(timeIntervalSince1970: 100) as Date?, marks: true),
		(lineType: ChatLineKind.privateMessage, serverTimestamp: nil as Date?, marks: false),
		(lineType: ChatLineKind.join, serverTimestamp: Date(timeIntervalSince1970: 100) as Date?, marks: false),
	])
	func onlyServerStampedConversationLinesPlaceTheMarker(
		lineType: ChatLineKind,
		serverTimestamp: Date?,
		marks: Bool
	) {
		var line = ChatLine()
		line.lineType = lineType
		line.serverTimestamp = serverTimestamp
		#expect((line.readMarkerTimestamp != nil) == marks)
	}
}
