// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What every connection in the process has sent and received.

 A running total for the session, shown by the diagnostics command. The counts
 wrap rather than trap: a long-lived session on a busy network is allowed to
 outrun the counter, and nothing branches on the number. */
nonisolated struct ConnectionTraffic {
	private(set) var messagesSent: UInt = 0
	private(set) var messagesReceived: UInt = 0
	private(set) var bandwidthIn: UInt64 = 0
	private(set) var bandwidthOut: UInt64 = 0

	mutating func noteSent(length: UInt) {
		messagesSent &+= 1
		bandwidthOut &+= UInt64(length)
	}

	mutating func noteReceived(length: UInt) {
		messagesReceived &+= 1
		bandwidthIn &+= UInt64(length)
	}
}

/** Holds off idle system sleep while a session is logged in.

 Only idle system sleep: `.userInitiated` would also disable App Nap and sudden
 and automatic termination for as long as a server is connected, none of which
 keeping the Mac awake needs. */
@MainActor
final class SleepPrevention {
	private var activity: (any NSObjectProtocol)?

	/// Takes or drops the assertion, whichever `shouldHold` asks for. Holding
	/// one that is already held, or dropping one that is not, does nothing.
	func refresh(shouldHold: Bool) {
		if shouldHold, activity == nil {
			activity = ProcessInfo.processInfo.beginActivity(
				options: .idleSystemSleepDisabled,
				reason: "Keeping the Mac awake while connected to IRC"
			)
		} else if !shouldHold, let activity {
			ProcessInfo.processInfo.endActivity(activity)
			self.activity = nil
		}
	}
}

struct ChatSessionListWasModified: SubjectMessage {
	typealias Subject = ChatSession

	nonisolated static let name = Notification.Name("Glasstual.chatSessionListWasModified")

	let subject: ChatSession
}

struct ChatSessionWillDestroySession: SubjectMessage {
	typealias Subject = ServerSession

	nonisolated static let name = Notification.Name("Glasstual.chatSessionWillDestroySession")

	let subject: ServerSession
}

extension ChatSession {
	// MARK: - Automatic away

	/// Records that `reason` started or stopped holding and brings every
	/// network in line.
	func setAutoAwayReason(_ reason: AutoAwayReason, holds: Bool) {
		if holds {
			autoAwayReasons.insert(reason)
		} else {
			autoAwayReasons.remove(reason)
		}
		applyAutoAway()
	}

	/// Installs or removes the Focus filter, then brings every network in line.
	func setFocusFilter(_ filter: FocusFilterState?) {
		focusFilter = filter
		focusFilterGeneration += 1
		applyAutoAway()
	}

	/** Installs a filter that was read from the system, unless the system has
	 installed or removed one since `generation` was noted. That read is older
	 than the delivery and would put back a filter the Focus has since ended.
	 Returns whether the filter was installed. */
	@discardableResult
	func restoreFocusFilter(_ filter: FocusFilterState, readAtGeneration generation: Int) -> Bool {
		guard generation == focusFilterGeneration else { return false }
		setFocusFilter(filter)
		return true
	}

	/// Whether the idle reason currently holds.
	var isIdleAway: Bool {
		autoAwayReasons.contains(.idle)
	}

	/** Sets or clears the automatic away on every network from the reasons that
	 hold for it. A manual away is left alone by `ServerSession.applyAutoAway`. */
	func applyAutoAway() {
		for session in sessions {
			var reasons = autoAwayReasons
			if focusFilter?.setsAway(onNetwork: session.config.uniqueIdentifier) == true {
				reasons.insert(.focus)
			}

			guard let owner = AutoAwayReason.owner(of: reasons) else {
				session.applyAutoAway(owner: nil, message: nil)
				continue
			}

			let message = AutoAwayReason.message(
				for: owner,
				idleMessage: environment.settings.idleAwayMessage,
				focusMessage: focusFilter?.awayMessage,
				fallback: String(localized: .IRC.beBackLater)
			)
			session.applyAutoAway(owner: owner, message: message)
		}
	}
}
