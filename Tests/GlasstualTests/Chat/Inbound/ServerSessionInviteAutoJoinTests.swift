// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
struct ServerSessionInviteAutoJoinTests {
	private static let autoJoinKey = SettingsKeys.Connection.autojoinOnInvite.name

	private func withAutoJoinOnInvite(_ body: () throws -> Void) rethrows {
		let defaults = GlasstualUserDefaults.container
		let original = defaults.bool(forKey: Self.autoJoinKey)

		defaults.set(true, forKey: Self.autoJoinKey)
		defer { defaults.set(original, forKey: Self.autoJoinKey) }

		try body()
	}

	private func loggedInSession() -> TestServerSession {
		let session = TestServerSession()
		session.userNickname = "mynick"
		session.markAsLoggedIn()
		return session
	}

	private func sentLines(of session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	/// `JOIN 0` parts every channel, and anybody may send an INVITE.
	@Test
	func inviteToZeroIsNotAutoJoined() throws {
		try withAutoJoinOnInvite {
			let session = loggedInSession()
			let message = try #require(Message(line: ":evil!u@h INVITE mynick 0", on: session))

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN") } == false)
		}
	}

	@Test
	func inviteToANonChannelNameIsNotAutoJoined() throws {
		try withAutoJoinOnInvite {
			let session = loggedInSession()
			let message = try #require(Message(line: ":evil!u@h INVITE mynick notachannel", on: session))

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN") } == false)
		}
	}

	/// `JOIN` takes a list, so one invitation could join several channels.
	@Test(arguments: ["#room,#other", "#room,0", ":#room #other"])
	func inviteToSeveralChannelsIsNotAutoJoined(target: String) throws {
		try withAutoJoinOnInvite {
			let session = loggedInSession()
			let message = try #require(Message(line: ":evil!u@h INVITE mynick \(target)", on: session))

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN") } == false)
		}
	}

	@Test
	func inviteToARealChannelIsStillAutoJoined() throws {
		try withAutoJoinOnInvite {
			let session = loggedInSession()
			let message = try #require(Message(line: ":friend!u@h INVITE mynick #room", on: session))

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN #room") })
		}
	}

	/// An invitation read back from history is a record: joining on it, or
	/// announcing it, would act on an invitation that may have lapsed.
	@Test
	func replayedInviteIsPrintedButNotActedOn() throws {
		try withAutoJoinOnInvite {
			let fixture = ChatEnvironmentFixture()
			let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
			session.userNickname = "mynick"
			session.markAsLoggedIn()
			var message = try #require(Message(line: ":friend!u@h INVITE mynick #room", on: session))
			message.isReplayed = true

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN") } == false)
			#expect(fixture.notifications.posted.isEmpty)
			#expect(session.printedLines.count == 1)
		}
	}

	@Test
	func liveInviteIsAnnounced() throws {
		try withAutoJoinOnInvite {
			let fixture = ChatEnvironmentFixture()
			let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
			session.userNickname = "mynick"
			session.markAsLoggedIn()
			let message = try #require(Message(line: ":friend!u@h INVITE mynick #room", on: session))

			session.receiveInvite(message)

			#expect(fixture.notifications.posted.count == 1)
		}
	}

	@Test
	func inviteFromAnIgnoredUserIsNeitherJoinedNorAnnounced() throws {
		try withAutoJoinOnInvite {
			let fixture = ChatEnvironmentFixture()
			let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
			session.userNickname = "mynick"
			session.markAsLoggedIn()
			session.config.ignoreList = [.newIgnoreEntry(forHostmask: "spammer!*@*")]
			let message = try #require(Message(line: ":spammer!u@h INVITE mynick #room", on: session))

			session.receiveInvite(message)

			#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN") } == false)
			#expect(fixture.notifications.posted.isEmpty)
			#expect(session.printedLines.count == 0)
		}
	}

	@Test
	func inviteFromAMutedUserIsNotAnnounced() throws {
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.userNickname = "mynick"
		session.markAsLoggedIn()
		session.setUserMuted(true, nickname: "noisy")
		let message = try #require(Message(line: ":noisy!u@h INVITE mynick #room", on: session))

		session.receiveInvite(message)

		#expect(fixture.notifications.posted.isEmpty)
	}

	/// The user typing `/join 0` deliberately is a different path and keeps
	/// working.
	@Test
	func explicitJoinZeroStillWorks() {
		let session = loggedInSession()

		session.joinUnlistedChannel("0", password: nil)

		#expect(sentLines(of: session).contains { $0.hasPrefix("JOIN 0") })
	}
}
