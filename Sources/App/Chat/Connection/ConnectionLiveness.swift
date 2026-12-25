// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// When the server was last heard from, and the PING timer that watches it.
struct ConnectionLiveness {
	let pongTimer: SessionTimer
	/// System uptime at the last line received. Uptime, because a change of the
	/// wall clock says nothing about how long the server has been quiet.
	var lastMessageUptime: TimeInterval = 0
	/// Whether the user has already been told this connection went quiet, so
	/// that the warning is printed once rather than every timeout.
	var timeoutWarningShown = false

	mutating func resetForTeardown() {
		lastMessageUptime = 0
		timeoutWarningShown = false
	}
}

extension ServerSession {
	func receivePing(_ message: Message) {
		guard !message.params.isEmpty else { return }
		sendPong(message.sequence(0))
		applyMessageRules(to: message)
	}

	func startPongTimer() {
		guard !liveness.pongTimer.isActive else { return }
		liveness.pongTimer.start(ConnectionTimerPolicy.pongCheckInterval, repeats: true)
	}

	func stopPongTimer() {
		guard liveness.pongTimer.isActive else { return }
		liveness.pongTimer.stop()
	}

	func onPongTimer() {
		guard isLoggedIn else {
			stopPongTimer()
			return
		}

		let elapsed = ProcessInfo.processInfo.systemUptime - liveness.lastMessageUptime
		switch ConnectionTimerPolicy.pongAction(
			elapsed: elapsed,
			eofReceived: socket?.EOFReceived ?? false,
			disconnectOnTimeout: config.performDisconnectOnPongTimer,
			pingEnabled: config.performPongTimer,
			warningAlreadyShown: liveness.timeoutWarningShown
		) {
		case .disconnect:
			printDebugInformation(String(localized: .IRC.minutesHaveElapsedSinceLastResponse(Float(elapsed / 60))), in: nil)
			disconnect()
		case .warnTimeout:
			liveness.timeoutWarningShown = true
			printDebugInformation(String(localized: .IRC.minutesHaveElapsedSinceLastResponseFromThis(Float(elapsed / 60))), in: nil)
		case .ping:
			if let serverAddress {
				sendPing(serverAddress)
			}
		case .none:
			break
		}
	}
}
