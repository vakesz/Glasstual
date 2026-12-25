// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

enum ConnectionTimerPolicy {
	static let pingInterval: TimeInterval = 270
	static let pongCheckInterval: TimeInterval = 30
	static let reconnectInterval: TimeInterval = 20
	static let maximumReconnectInterval: TimeInterval = 300
	static let stableRegistrationInterval: TimeInterval = 60
	static let retryInterval: TimeInterval = 240
	static let timeoutInterval: TimeInterval = 360

	/** How long to wait before reconnection attempt number `attempt`.

	 A fixed twenty seconds forever is a session that keeps knocking at the same
	 rate whether the server bounced once or has been down since yesterday, and
	 a network outage has every session on it knock in lockstep. The delay
	 doubles from twenty seconds to a five-minute ceiling, and `jitter` — a
	 fraction the caller draws at random — takes up to a quarter of it back off
	 again so that the attempts spread out instead of arriving together. */
	static func reconnectDelay(attempt: UInt, jitter: Double) -> TimeInterval {
		// Capped before the shift so that a long-running session cannot overflow it.
		let doublings = min(attempt, 8)
		let backoff = min(reconnectInterval * TimeInterval(1 << doublings), maximumReconnectInterval)
		let spread = backoff * 0.25 * min(max(jitter, 0), 1)

		return max(1, backoff - spread)
	}

	enum PongAction: Equatable {
		case none
		case ping
		case warnTimeout
		case disconnect
	}

	/** What a quiet connection calls for.

	 Silence is evidence only when the server was asked to speak: with pinging
	 off, a quiet server is simply quiet, and only a closed read stream shows
	 that the connection is gone. */
	static func pongAction(
		elapsed: TimeInterval,
		eofReceived: Bool,
		disconnectOnTimeout: Bool,
		pingEnabled: Bool,
		warningAlreadyShown: Bool
	) -> PongAction {
		if elapsed >= timeoutInterval {
			if eofReceived || (disconnectOnTimeout && pingEnabled) {
				return .disconnect
			}
			guard pingEnabled else { return .none }
			return warningAlreadyShown ? .none : .warnTimeout
		}
		if elapsed >= pingInterval, pingEnabled {
			return .ping
		}
		return .none
	}
}
