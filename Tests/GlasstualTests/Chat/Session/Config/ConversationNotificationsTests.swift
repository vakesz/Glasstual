// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Conversation notifications")
struct ConversationNotificationsTests {
	private static func calendar(_ zone: String) throws -> Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: zone))
		return calendar
	}

	private static func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, in calendar: Calendar) throws -> Date {
		try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)))
	}

	// MARK: - When a mute is in force

	@Test("A timed mute is over the moment it ends, whatever the clock did before")
	func timedMuteFollowsTheDate() {
		let end = Date(timeIntervalSince1970: 1_800_000_000)
		let notifications = ConversationNotifications(level: nil, mute: .until(end))

		#expect(notifications.isMuted(at: end.addingTimeInterval(-1)))
		#expect(notifications.isMuted(at: end) == false)
		#expect(notifications.isMuted(at: end.addingTimeInterval(1)) == false)
		// The clock moved back an hour: the end is ahead again.
		#expect(notifications.isMuted(at: end.addingTimeInterval(-3600)))
		// It was years ahead when the mute was started.
		#expect(notifications.isMuted(at: end.addingTimeInterval(-400 * 24 * 60 * 60)) == false)
	}

	@Test("Off is never muted and a mute without an end always is")
	func muteWithoutAnEnd() {
		#expect(ConversationNotifications(level: nil, mute: .off).isMuted(at: .now) == false)
		#expect(ConversationNotifications(level: nil, mute: .untilTurnedOff).isMuted(at: .distantFuture))
	}

	// MARK: - The mutes a person can start

	@Test("One hour and eight hours are counted from now")
	func hours() {
		let now = Date(timeIntervalSince1970: 1_800_000_000)

		#expect(MuteDuration.oneHour.mute(from: now) == .until(now.addingTimeInterval(3600)))
		#expect(MuteDuration.eightHours.mute(from: now) == .until(now.addingTimeInterval(8 * 3600)))
		#expect(MuteDuration.untilTurnedOff.mute(from: now) == .untilTurnedOff)
	}

	@Test("Until tomorrow ends at the first eight in the morning at least four hours away", arguments: [
		(startHour: 0, startMinute: 30, endDay: 25),
		(startHour: 4, startMinute: 0, endDay: 25),
		(startHour: 4, startMinute: 1, endDay: 26),
		(startHour: 7, startMinute: 30, endDay: 26),
		(startHour: 22, startMinute: 0, endDay: 26),
	])
	func untilTomorrow(startHour: Int, startMinute: Int, endDay: Int) throws {
		let calendar = try Self.calendar("Europe/Budapest")
		let start = try Self.date(25, startHour, startMinute, in: calendar)

		#expect(try MuteDuration.untilTomorrow.mute(from: start, calendar: calendar)
			== .until(Self.date(endDay, 8, in: calendar)))
	}

	/// Clocks go forward on 29 March and back on 25 October 2026 in Budapest.
	@Test("Until tomorrow ends at eight on the wall clock across a daylight saving change", arguments: [
		(month: 3, day: 28, hours: 11.0), (month: 10, day: 24, hours: 13.0),
	])
	func untilTomorrowAcrossDaylightSaving(month: Int, day: Int, hours: Double) throws {
		let calendar = try Self.calendar("Europe/Budapest")
		let start = try Self.date(day, 20, month: month, in: calendar)
		let end = try Self.date(day + 1, 8, month: month, in: calendar)

		#expect(MuteDuration.untilTomorrow.mute(from: start, calendar: calendar) == .until(end))
		#expect(end.timeIntervalSince(start) == hours * 3600)
	}

	// MARK: - How it is stored

	@Test("Each mute sets the keys it is stored in and clears the other")
	func storedMutes() {
		let end = Date.now.addingTimeInterval(3600)
		var config = ConversationConfig(name: "#swift")

		config.notifications.mute = .until(end)
		#expect(config.pushNotifications)
		#expect(config.mutedUntil == end)
		config.notifications.mute = .untilTurnedOff
		#expect(config.pushNotifications == false)
		#expect(config.mutedUntil == nil)
		config.notifications.mute = .off
		#expect(config == ConversationConfig(uniqueIdentifier: config.uniqueIdentifier, name: "#swift"))
	}

	@Test("A level is stored only when it is not the one the kind has anyway")
	func storedLevels() {
		var channel = ConversationConfig(name: "#swift")
		var direct = ConversationConfig(name: "alice", type: .direct)
		#expect(channel.effectiveNotificationLevel == .mentions)
		#expect(direct.effectiveNotificationLevel == .allMessages)

		channel.notifications.level = .allMessages
		direct.notifications.level = .mentions
		#expect(channel.notificationLevel == .allMessages)
		#expect(direct.notificationLevel == .mentions)

		channel.notifications.level = .mentions
		direct.notifications.level = .allMessages
		#expect(channel.notificationLevel == nil)
		#expect(direct.notificationLevel == nil)
	}

	// MARK: - The setter

	@Test("Setting a mute keeps the other settings, is stored with the connection and is announced once")
	func setNotifications() throws {
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#swift"))
		var changes = 0
		fixture.environment.services.conversationMuteDidChange = { changes += 1 }

		channel.setNotifications(ConversationNotifications(level: .allMessages, mute: .off))
		#expect(changes == 0)
		channel.setNotifications(ConversationNotifications(level: .allMessages, mute: .untilTurnedOff))
		channel.setNotifications(ConversationNotifications(level: .allMessages, mute: .untilTurnedOff))

		#expect(changes == 1)
		#expect(channel.config.notificationLevel == .allMessages)
		#expect(session.config.conversationList.first?.pushNotifications == false)
	}

	@Test("Muted messages leave the Dock badge alone, and mentions still count")
	func dockBadge() {
		let channel = Conversation(config: ConversationConfig(name: "#swift"))
		channel.dockUnreadCount = 5
		channel.nicknameHighlightCount = 2
		#expect(DockIcon.attentionCount(for: channel) == 5)

		channel.setNotifications(ConversationNotifications(level: nil, mute: .until(.now.addingTimeInterval(3600))))
		#expect(DockIcon.attentionCount(for: channel) == 2)
		channel.setNotifications(ConversationNotifications(level: nil, mute: .until(.now.addingTimeInterval(-1))))
		#expect(DockIcon.attentionCount(for: channel) == 5)
	}
}
