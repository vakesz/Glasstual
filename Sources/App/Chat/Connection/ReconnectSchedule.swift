// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Whether and when the session comes back after a connection ends.

 Reconnecting is not one flag: a disconnect the user asked for must not come
 back, one the sleep handler caused must, and the interval between attempts
 grows with how many have already failed. */
struct ReconnectSchedule {
	/// Whether this attempt or its pending retry should continue reconnecting.
	var isEnabled = false
	/// Whether ``isEnabled`` was set by going to sleep rather than by the
	/// user, which is what tells waking up to reconnect.
	var isEnabledForSleepMode = false
	/// How many attempts have been scheduled since a registration last held,
	/// which is what the backoff is computed from.
	var attemptCount: UInt = 0
	/// System uptime when this connection registered, or nil while it has not.
	var registeredAt: TimeInterval?
	/// Seconds to wait before the connection this schedule is holding back.
	var connectDelay: UInt = 0
	let timer: SessionTimer

	/// Clears the backoff when the ending connection stayed registered long
	/// enough to show the endpoint is usable.
	mutating func clearBackoffIfRegistrationHeld(until uptime: TimeInterval) {
		guard let registeredAt,
		      uptime - registeredAt >= ConnectionTimerPolicy.stableRegistrationInterval else { return }
		attemptCount = 0
	}
}

extension ServerSession {
	/** Schedules the next reconnection attempt.

	 The run is one-shot rather than repeating because each attempt waits longer
	 than the last: a disconnect that leaves `reconnect.isEnabled` set brings the
	 session back here, and `onReconnectTimer` re-arms the schedule itself when
	 the attempt it started never got as far as connecting. */
	func startReconnectTimer() {
		guard isTerminating == false else { return }
		let enabled = reconnect.isEnabledForSleepMode
			? !config.autoSleepModeDisconnect
			: config.autoReconnect
		guard enabled else { return }
		scheduleReconnect()
	}

	/// Arms the next attempt with the usual backoff, whatever the reconnect
	/// settings say. A server redirect comes here directly: it finishes the
	/// connection the user asked for, so it does not depend on them.
	func scheduleReconnect() {
		guard isTerminating == false, !reconnect.timer.isActive else { return }
		reconnect.isEnabled = true
		let delay = ConnectionTimerPolicy.reconnectDelay(
			attempt: reconnect.attemptCount,
			jitter: .random(in: 0 ... 1)
		)
		reconnect.attemptCount &+= 1
		reconnect.timer.start(delay, repeats: false)
	}

	func stopReconnectTimer() {
		guard reconnect.timer.isActive else { return }
		reconnect.timer.stop()
	}

	func onReconnectTimer() {
		guard reconnect.isEnabled, !isConnecting, !isConnected else { return }

		connect(.reconnect)

		/* `connect` refuses while the machine is asleep, while the session is
		 quitting, and when there is no endpoint to take. Nothing else would put
		 the schedule back, so it is put back here rather than letting the one
		 refusal end automatic reconnection for the session. */
		guard !isConnecting, !isConnected, !isTerminating, reconnect.isEnabled else { return }

		startReconnectTimer()
	}

	func startRetryTimer() {
		guard !retryTimer.isActive else { return }
		retryTimer.start(ConnectionTimerPolicy.retryInterval)
	}

	func stopRetryTimer() {
		guard retryTimer.isActive else { return }
		retryTimer.stop()
	}

	func onRetryTimer() {
		guard isConnected else { return }
		addDisconnectCallback { [weak self] in
			self?.connect(.retry)
		}
		disconnect()
	}
}
