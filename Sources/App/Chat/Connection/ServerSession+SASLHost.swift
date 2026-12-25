// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
import IRCProtocol

/// Posted when the status of a connection's SASL exchange changes.
struct SASLExchangeStatusDidChange: SubjectMessage {
	typealias Subject = ServerSession

	nonisolated static let name = Notification.Name("Glasstual.saslExchangeStatusDidChange")

	let subject: ServerSession
}

// MARK: - Credentials

extension ServerSession: SASLHost {
	/** The key ECDSA signs with: an unflushed edit if there is one, and
	 otherwise the keychain snapshot the connection loaded. Nil when none is
	 configured, when the stored value is not a P-256 key, and when the
	 connection went to a host outside the network's configured servers —
	 naming the account to one is what the password rules already refuse. */
	var saslSigningKey: P256.Signing.PrivateKey? {
		guard withholdsAccountCredentials == false else { return nil }
		let stored = config.pendingSASLSigningKey.value(
			orStored: sessionCredentials.password(for: config.saslSigningKeyKeychainItem)
		)

		return stored.flatMap(ECDSASigningKey.privateKey(fromStored:))
	}

	var withholdsAccountCredentials: Bool {
		sessionCredentials.withholdsAccountCredentials
	}

	/// How far the open connection vouches for the server, in the terms
	/// ``permitsCredentialsInClear`` and the consent alert already use.
	var saslTransportAssurance: SASLTransportAssurance {
		guard isSecured else {
			return .plaintext(clearCredentialsAllowed: permitsCredentialsInClear)
		}
		guard socket?.certificateAssurance == .unverified else {
			return .verifiedTLS
		}
		return .unverifiedTLS(consented: hasCredentialConsent, mayAsk: mayAskToSendCredentials)
	}

	func askToSendSASLCredential(
		sent: @escaping @MainActor () -> Void,
		declined: @escaping @MainActor () -> Void
	) {
		sessionCredentials.reportedWithheldCredentials = true
		askToSendCredentials(sent: { _ in sent() }, declined: { _ in declined() })
	}

	func askForSASLBearerToken(_ answer: @escaping @MainActor (String) -> Void) {
		let request = SASLNegotiator.bearerTokenRequest(connectionName: config.connectionName)
		requestAnswer(request, boundToConnection: false, unattended: .alternate) { _, given in
			guard given.response == .default, let token = given.text, token.isEmpty == false else { return }
			answer(token)
		}
	}

	func saveConfig(_ config: ServerConfig) {
		updateConfig(config)
		chatSession?.save()
	}
}

// MARK: - Capability

extension ServerSession {
	var offeredSASLMechanisms: [String]? {
		capabilityNegotiation.offeredCapabilities["sasl"]
	}

	var isSASLAcknowledged: Bool {
		capabilityNegotiation.isAcknowledged("sasl")
	}

	func requestSASLCapability() {
		capabilityNegotiation.noteRequested("sasl")
		sendCapability("REQ", data: "sasl")
	}

	var holdsNegotiationForSASL: Bool {
		capabilityNegotiation.holds.contains(.sasl)
	}

	func dropNegotiationHoldForSASL() {
		capabilityNegotiation.holds.remove(.sasl)
	}
}

// MARK: - Outcome

extension ServerSession {
	var signedInAccount: String? {
		identity.account
	}

	func saslExchangeStatusDidChange() {
		SASLExchangeStatusDidChange(subject: self).post()
	}
}
