// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Where an ECDSA-NIST256P-CHALLENGE exchange stands. The client carries the
/// key, so the session keeps it only while the exchange is running.
enum ECDSAChallengeExchange {
	/// The account name went out; the server's challenge is next.
	case sentIdentity(ECDSAChallengeClient)
	/// The signature went out; the server's verdict is next.
	case answered
}

/// Where an OAUTHBEARER exchange stands.
enum OAuthBearerExchange: Equatable {
	/// The token went out; the server's verdict is next.
	case sentInitialResponse
	/// The server answered with an error, which was acknowledged; its 904 is next.
	case acknowledgedError(OAuthBearerFailure?)
}

/// Whether the exchange signs in during registration or again afterwards.
enum SASLExchangePhase: Equatable {
	case registration
	/// SASL 3.2 re-authentication on a registered connection. `wasIdentified`
	/// is restored if it fails; `explicit` is the one mechanism the user asked
	/// for, which gets no fallback.
	case reauthentication(wasIdentified: Bool, explicit: SASLMechanism?)
}

/** A secret as the server was given it.

 The settings can be edited while the connection is open, and hold a secret for
 another account or server from then on. This one is what the server has. */
nonisolated enum SASLDisclosedSecret: Sendable, Equatable {
	case password(username: String, password: String)
	/// The token says whose it is. The name is only for showing.
	case bearerToken(String, username: String)

	var username: String {
		switch self {
		case let .password(username, _), let .bearerToken(_, username): username
		}
	}
}

/** One attempt to sign in with one mechanism.

 Falling back to another mechanism is another exchange, so nothing of a refused
 attempt can reach the next one. */
struct SASLExchange {
	/// What the mechanism has to remember between the server's messages.
	enum Proof {
		/// Nothing yet, and nothing ever for `PLAIN` and `EXTERNAL`.
		case none
		case scram(SCRAMClient)
		case ecdsa(ECDSAChallengeExchange)
		case oauth(OAuthBearerExchange)
	}

	let mechanism: SASLMechanism
	let phase: SASLExchangePhase
	/// Whether the mechanism has been named to the server. It is chosen first
	/// and the exchange starts afterwards.
	var isRunning = false
	/// The chunks of a server message that has not ended yet.
	var incomingPayload: String?
	var proof = Proof.none
	/// The secret that went out, for the mechanisms that send theirs.
	var disclosedSecret: SASLDisclosedSecret?

	var scramClient: SCRAMClient? {
		if case let .scram(client) = proof {
			return client
		}
		return nil
	}
}
