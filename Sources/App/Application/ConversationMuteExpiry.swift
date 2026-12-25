// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** Takes the bell off a conversation when its timed mute is over.

 Whether something notifies is decided by the date when it happens. This only
 redraws the sidebar and the Dock badge at the earliest end, and drops the
 values that are over, so a late timer costs nothing but a late redraw. */
@MainActor
final class ConversationMuteExpiry: ChatSessionPresenting {
	/// Added to a wait, so the timer never fires a moment before the end.
	private static let margin: TimeInterval = 0.5

	private let sessions: @MainActor () -> [ServerSession]
	private let redraw: @MainActor () -> Void
	private let now: @MainActor () -> Date
	private let clock: TimerClock
	private var timer: SessionTimer?
	private var isRefreshing = false
	private var observers: [Task<Void, Never>] = []

	/// `sessions` answers none while the application quits.
	init(
		sessions: @escaping @MainActor () -> [ServerSession],
		redraw: @escaping @MainActor () -> Void,
		now: @escaping @MainActor () -> Date = { Date() },
		clock: TimerClock = .continuous
	) {
		self.sessions = sessions
		self.redraw = redraw
		self.now = now
		self.clock = clock
	}

	isolated deinit {
		observers.forEach { $0.cancel() }
	}

	/// Settles the mutes that ended while the application was not running, and
	/// from here on follows waking and changes of the system clock.
	func start() {
		guard observers.isEmpty else { return }
		observers = [
			observe(NSWorkspace.didWakeNotification, on: NSWorkspace.shared.notificationCenter),
			observe(.NSSystemClockDidChange, on: .default),
		]
		refresh()
	}

	/// Follows a mute that was started, ended or changed.
	func muteDidChange() {
		guard isRefreshing == false else { return }
		redraw()
		reschedule()
	}

	/// A conversation can arrive or go away with its mute.
	func chatSessionSidebarDidChange(_: ChatSession) {
		reschedule()
	}

	/// Drops the mutes that are over, redraws and waits for the next end.
	func refresh() {
		isRefreshing = true
		let date = now()
		for conversation in conversations {
			var notifications = conversation.config.notifications
			guard case let .until(end) = notifications.mute, end <= date else { continue }
			notifications.mute = .off
			conversation.setNotifications(notifications)
		}
		isRefreshing = false
		redraw()
		reschedule()
	}

	private var conversations: [Conversation] {
		sessions().flatMap(\.conversationList)
	}

	private func reschedule() {
		timer?.stop()
		timer = nil

		let date = now()
		let ends = conversations.compactMap { conversation -> Date? in
			guard case let .until(end) = conversation.config.notifications.activeMute(at: date) else { return nil }
			return end
		}
		guard let end = ends.min() else { return }

		timer = SessionTimer.once(after: end.timeIntervalSince(date) + Self.margin, clock: clock) { [weak self] in
			self?.refresh()
		}
	}

	private func observe(_ name: Notification.Name, on center: NotificationCenter) -> Task<Void, Never> {
		Task { [weak self] in
			for await _ in center.notifications(named: name).map({ _ in () }) {
				self?.refresh()
			}
		}
	}
}
