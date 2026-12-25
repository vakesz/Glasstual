// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Read markers", .serialized)
struct ServerSessionReadMarkerTests: ServerSessionHistoryFixture {
	@Test("A read marker at the newest line clears the unread counts, and a star does not")
	func receivedReadMarkerAtNewestLineClearsUnreadCounts() throws {
		let session = makeHistorySession()
		session.enableCapability(.readMarker)

		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_700_000_000)

			index(chatLine(messageIdentifier: "r1", nickname: "a", text: "hi", date: date), for: channel)
			channel.unreadCount = 3
			channel.nicknameHighlightCount = 1

			let olderMarker = try message(
				":irc.example.net MARKREAD #chat timestamp=2023-11-14T22:13:19.000Z",
				on: session
			)
			let newestMarker = try message(
				":irc.example.net MARKREAD #chat timestamp=2023-11-14T22:13:20.000Z",
				on: session
			)
			let starMarker = try message(":irc.example.net MARKREAD #chat *", on: session)

			session.readMarkers.receive(olderMarker)

			#expect(channel.unreadCount == 3)
			#expect(channel.nicknameHighlightCount == 1)

			session.readMarkers.receive(newestMarker)

			#expect(channel.unreadCount == 0)
			#expect(channel.nicknameHighlightCount == 0)
			#expect(channel.isUnread == false)

			channel.unreadCount = 1
			session.readMarkers.receive(starMarker)

			#expect(channel.unreadCount == 1)
		}
	}

	@Test("The reader's own message after the marker is not unread")
	func ownMessageIsNotUnread() throws {
		let session = makeHistorySession()
		session.enableCapability(.readMarker)
		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_700_000_000)
			index(chatLine(messageIdentifier: "r1", nickname: "a", text: "hi", date: date), for: channel)
			var own = chatLine(messageIdentifier: "r2", nickname: "me", text: "hello", date: date.addingTimeInterval(5))
			own.memberType = .localUser
			index(own, for: channel)
			channel.unreadCount = 1

			try session.readMarkers.receive(message(
				":irc.example.net MARKREAD #chat timestamp=2023-11-14T22:13:20.000Z", on: session
			))

			#expect(channel.unreadCount == 0)
		}
	}

	@Test("A pending read marker cannot acknowledge a later unseen message")
	func pendingReadMarkerCapturesViewedDate() throws {
		let session = makeHistorySession()
		session.enableCapability(.readMarker)
		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_700_000_000)
			index(chatLine(messageIdentifier: "seen", nickname: "a", text: "seen", date: date), for: channel)
			session.readMarkers.markConversation(asRead: channel)
			index(chatLine(messageIdentifier: "unseen", nickname: "a", text: "unseen",
			               date: date.addingTimeInterval(5)), for: channel)
			session.readMarkers.sendPending()
			#expect(sentLines(of: session) == ["MARKREAD #chat timestamp=2023-11-14T22:13:20.000Z"])
		}
	}

	@Test("A read marker is sent once for each newest line, not once per request")
	func readMarkerIsSentOncePerNewestLine() throws {
		let session = makeHistorySession()
		session.enableCapability(.readMarker)

		try withChannel(named: "#chat", on: session) { channel in
			session.readMarkers.markConversation(asRead: channel)
			session.readMarkers.sendPending()
			#expect(session.sentLines.count == 0)

			let date = Date(timeIntervalSince1970: 1_700_000_000)
			index(chatLine(messageIdentifier: "r1", nickname: "a", text: "hi", date: date), for: channel)

			session.readMarkers.markConversation(asRead: channel)
			session.readMarkers.markConversation(asRead: channel)
			session.readMarkers.sendPending()

			#expect(sentLines(of: session) == ["MARKREAD #chat timestamp=2023-11-14T22:13:20.000Z"])

			session.readMarkers.markConversation(asRead: channel)
			session.readMarkers.sendPending()
			#expect(session.sentLines.count == 1)

			index(
				chatLine(messageIdentifier: "r2", nickname: "a", text: "again", date: date.addingTimeInterval(5)),
				for: channel
			)
			session.readMarkers.markConversation(asRead: channel)
			session.readMarkers.sendPending()

			#expect(sentLines(of: session).last == "MARKREAD #chat timestamp=2023-11-14T22:13:25.000Z")
			#expect(session.sentLines.count == 2)
		}
	}

	@Test("Selecting a channel asks for its history and its read marker")
	func readMarkerIsQueriedOnActivation() throws {
		let session = makeHistorySession()
		session.enableCapability(.readMarker)

		try withChannel(named: "#chat", on: session) { channel in
			session.noteConversationActivated(channel)

			#expect(sentLines(of: session) == ["CHATHISTORY LATEST #chat * 100", "MARKREAD #chat"])
		}
	}

	@Test("No read marker is sent without the capability")
	func readMarkerIsNotSentWithoutTheCapability() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			index(chatLine(messageIdentifier: "r1", nickname: "a", text: "hi", date: Date()), for: channel)
			session.readMarkers.send(for: channel, date: Date())

			#expect(session.sentLines.count == 0)
		}
	}
}
