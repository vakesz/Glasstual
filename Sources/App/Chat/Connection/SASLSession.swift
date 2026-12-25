// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// A re-authentication waiting for the server to acknowledge `sasl`.
struct SASLReauthenticationRequest: Equatable {
	let explicit: SASLMechanism?
}

/// Where the last exchange of this connection stands, for the sign-in sheet.
enum SASLExchangeStatus: Equatable {
	case idle
	case inProgress(SASLMechanism)
	case succeeded(account: String?, mechanism: SASLMechanism)
	case failed(reason: String)
}

/** What one connection knows about signing in with SASL.

 The mechanisms the server offered, the ones it refused, and the exchange
 being run. It is a value the session owns, and a reset clears all of it. */
struct SASLSession {
	/// Raw, because sasl-3.2 has clients tolerate names they do not know.
	var offeredMechanisms: [String]?
	var triedMechanisms: [SASLMechanism] = []
	/// The mechanism of the last exchange that succeeded on this connection.
	var lastAuthenticatedMechanism: SASLMechanism?
	var pendingReauthentication: SASLReauthenticationRequest?
	var status = SASLExchangeStatus.idle
	/// The exchange that is chosen or running. Replace it through
	/// ``begin(_:phase:)`` and ``endExchange()``, which retire its proof.
	var exchange: SASLExchange?
	/// The SCRAM key derivation of the current exchange.
	var scramTask: Task<Void, Never>?

	/** Bounds the exchange.

	 A server that acknowledges `sasl` and then never answers `AUTHENTICATE`
	 leaves registration paused, and nothing else would notice before the
	 four-minute retry timer takes the whole connection down. */
	let timeoutTimer: SessionTimer

	/// Whether a mechanism has been named to the server and its verdict is due.
	var isNegotiating: Bool {
		exchange?.isRunning == true
	}

	/// Chooses the mechanism of the next exchange, which is not running yet.
	mutating func begin(_ mechanism: SASLMechanism, phase: SASLExchangePhase) {
		endExchange()
		exchange = SASLExchange(mechanism: mechanism, phase: phase)
	}

	/// Drops the exchange with everything it proved, and returns what it was.
	@discardableResult
	mutating func endExchange() -> SASLExchange? {
		scramTask?.cancel()
		scramTask = nil
		defer { exchange = nil }
		return exchange
	}

	/// Forgets everything the connection that ended had established.
	mutating func resetForTeardown() {
		endExchange()
		offeredMechanisms = nil
		triedMechanisms.removeAll()
		lastAuthenticatedMechanism = nil
		pendingReauthentication = nil
		status = .idle
	}
}
