// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Conversation mute expiry")
struct ConversationMuteExpiryTests {
	private final class Fixture {
		let chat = ChatEnvironmentFixture()
		let session: TestServerSession
		let clock = ManualTimerClock()
		var now = Date(timeIntervalSince1970: 1_800_000_000)
		var isQuitting = false
		private(set) var redraws = 0
		private(set) var expiry: ConversationMuteExpiry!

		init() {
			session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: chat)
			expiry = ConversationMuteExpiry(
				sessions: { [unowned self] in isQuitting ? [] : [session] },
				redraw: { [unowned self] in redraws += 1 },
				now: { [unowned self] in now },
				clock: clock.timerClock
			)
			chat.environment.services.conversationMuteDidChange = { [unowned self] in expiry.muteDidChange() }
		}

		func channel(_ name: String, mutedFor interval: TimeInterval) throws -> Conversation {
			let channel = try #require(session.findConversationOrCreate(name))
			channel.setNotifications(ConversationNotifications(
				level: nil, mute: .until(now.addingTimeInterval(interval))
			))
			return channel
		}

		func pass(_ interval: TimeInterval) async {
			now.addTimeInterval(interval)
			await clock.advance(by: interval)
		}
	}

	@Test("The earliest mute ends first, and the next one is waited for after it")
	func endsInOrder() async throws {
		let fixture = Fixture()
		defer { fixture.clock.finish() }
		let late = try fixture.channel("#late", mutedFor: 7200)
		let early = try fixture.channel("#early", mutedFor: 3600)
		let redraws = fixture.redraws

		await fixture.pass(3601)
		#expect(early.config.notifications.mute == .off)
		#expect(late.config.mutedUntil != nil)
		#expect(fixture.redraws == redraws + 1)

		await fixture.pass(3600)
		#expect(late.config.notifications.mute == .off)
	}

	@Test("A mute turned off early is not waited for")
	func turnedOffEarly() async throws {
		let fixture = Fixture()
		defer { fixture.clock.finish() }
		let channel = try fixture.channel("#chat", mutedFor: 3600)
		channel.setNotifications(ConversationNotifications(level: nil, mute: .off))
		let redraws = fixture.redraws

		await fixture.pass(7200)

		#expect(fixture.redraws == redraws)
	}

	@Test("A mute that ended while the application was away is dropped, and one without an end stays")
	func refreshDropsWhatIsOver() throws {
		let fixture = Fixture()
		let over = try fixture.channel("#over", mutedFor: 60)
		let kept = try #require(fixture.session.findConversationOrCreate("#kept"))
		kept.setNotifications(ConversationNotifications(level: .allMessages, mute: .untilTurnedOff))
		fixture.now.addTimeInterval(120)

		fixture.expiry.refresh()

		#expect(over.config.mutedUntil == nil)
		#expect(kept.config.notifications == ConversationNotifications(level: .allMessages, mute: .untilTurnedOff))
	}

	/// The end comes back within reach when the clock is set right again.
	@Test("An end too far ahead is kept but not in force")
	func distantEndIsKept() throws {
		let fixture = Fixture()
		let channel = try fixture.channel("#chat", mutedFor: 2 * ConversationNotifications.longestMute)

		fixture.expiry.refresh()

		#expect(channel.config.mutedUntil != nil)
		#expect(channel.config.notifications.isMuted(at: fixture.now) == false)
	}

	@Test("Nothing is stored while the application quits")
	func quitting() throws {
		let fixture = Fixture()
		let channel = try fixture.channel("#chat", mutedFor: 60)
		fixture.now.addTimeInterval(120)
		fixture.isQuitting = true

		fixture.expiry.refresh()

		#expect(channel.config.mutedUntil != nil)
	}

	@Test("A channel added with its mute already running is waited for")
	func mutedChannelArrives() async {
		let fixture = Fixture()
		defer { fixture.clock.finish() }
		var config = ConversationConfig(name: "#new")
		config.mutedUntil = fixture.now.addingTimeInterval(60)
		fixture.chat.chatSession.addObserver(fixture.expiry)
		let channel = fixture.chat.chatSession.createConversation(with: config, on: fixture.session)

		await fixture.pass(61)

		#expect(channel.config.notifications.mute == .off)
	}
}
