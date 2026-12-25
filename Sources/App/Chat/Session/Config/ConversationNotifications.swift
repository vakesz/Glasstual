// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Which messages of a conversation reach the person as notifications. The raw
/// values are stored with the conversation.
nonisolated enum NotificationLevel: String, Codable, CaseIterable, Sendable {
	case allMessages
	case mentions

	/// The level a conversation has until the person picks one: everything
	/// someone writes to them directly, and only mentions in a channel.
	static func standard(for kind: ConversationKind) -> NotificationLevel {
		kind == .channel ? .mentions : .allMessages
	}

	/// The level to store: none for the one the kind has anyway.
	func unlessStandard(for kind: ConversationKind) -> NotificationLevel? {
		self == .standard(for: kind) ? nil : self
	}
}

/// How long a conversation stays quiet.
nonisolated enum NotificationMute: Equatable, Hashable, Sendable {
	case off
	case until(Date)
	case untilTurnedOff
}

/** What one conversation notifies about, and whether it is muted.

 Whether a timed mute is over is decided by the date at which something
 happens, so no timer has to run for a notification to be right. */
nonisolated struct ConversationNotifications: Equatable, Sendable {
	/// The longest a timed mute may still have to run. An end further away was
	/// written while a clock was wrong, and reads as no mute.
	static let longestMute: TimeInterval = 366 * 24 * 60 * 60

	/// `nil` follows the kind of conversation.
	var level: NotificationLevel?
	var mute: NotificationMute

	func isMuted(at date: Date) -> Bool {
		activeMute(at: date) != .off
	}

	/// The mute in force at `date`: `off` for a timed one that is over.
	func activeMute(at date: Date) -> NotificationMute {
		guard case let .until(end) = mute else { return mute }
		let remaining = end.timeIntervalSince(date)

		return remaining > 0 && remaining <= Self.longestMute ? mute : .off
	}
}

/// The mutes a person can start.
nonisolated enum MuteDuration: CaseIterable, Sendable {
	case oneHour
	case eightHours
	case untilTomorrow
	case untilTurnedOff

	/// The hour at which a mute until tomorrow ends.
	private static let morningHour = 8
	/// How long a mute until tomorrow lasts at the very least, so that one
	/// started early in the morning covers the day.
	private static let shortestNight: TimeInterval = 4 * 60 * 60

	func mute(from date: Date, calendar: Calendar = .autoupdatingCurrent) -> NotificationMute {
		switch self {
		case .oneHour: .until(date.addingTimeInterval(60 * 60))
		case .eightHours: .until(date.addingTimeInterval(8 * 60 * 60))
		case .untilTomorrow: .until(Self.morning(after: date, calendar: calendar))
		case .untilTurnedOff: .untilTurnedOff
		}
	}

	private static func morning(after date: Date, calendar: Calendar) -> Date {
		/* The search starts after the date it is given, and a morning exactly
		 that far away counts. */
		let earliest = date.addingTimeInterval(shortestNight - 1)

		return calendar.nextDate(
			after: earliest,
			matching: DateComponents(hour: morningHour, minute: 0, second: 0),
			matchingPolicy: .nextTime
		) ?? date.addingTimeInterval(24 * 60 * 60)
	}
}

nonisolated extension ConversationConfig {
	/// The level and the mute as one value, over the keys they are stored in.
	var notifications: ConversationNotifications {
		get {
			let mute: NotificationMute = if pushNotifications == false {
				.untilTurnedOff
			} else {
				mutedUntil.map(NotificationMute.until) ?? .off
			}

			return ConversationNotifications(level: notificationLevel, mute: mute)
		}
		set {
			notificationLevel = newValue.level?.unlessStandard(for: type)
			pushNotifications = newValue.mute != .untilTurnedOff
			mutedUntil = if case let .until(end) = newValue.mute {
				end
			} else {
				nil
			}
		}
	}

	var effectiveNotificationLevel: NotificationLevel {
		notificationLevel ?? .standard(for: type)
	}
}

extension Conversation {
	/// Sets what this conversation notifies about, and stores it.
	func setNotifications(_ value: ConversationNotifications) {
		var newConfig = config
		newConfig.notifications = value
		guard newConfig != config else { return }

		updateConfig(newConfig)

		if let session = associatedSession, let chatSession = session.chatSession,
		   chatSession.sessions.contains(where: { $0 === session })
		{
			chatSession.save()
		}
	}
}
