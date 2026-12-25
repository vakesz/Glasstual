// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CryptoKit
import Foundation
import IRCProtocol

/// The credentials SASL can sign in with, and how far the open connection
/// vouches for the server that would receive them.
protocol SASLCredentialHost: AnyObject {
	var config: ServerConfig { get }
	var socket: Connection? { get }
	var sessionNicknamePassword: String? { get }
	var sessionSASLBearerToken: String? { get }
	/// The key ECDSA signs with, when a usable one is configured.
	var saslSigningKey: P256.Signing.PrivateKey? { get }
	/// Whether the connection went to a host outside the network's configured servers.
	var withholdsAccountCredentials: Bool { get }
	var saslTransportAssurance: SASLTransportAssurance { get }

	/// Asks whether a credential may go to a server whose certificate was not
	/// checked. Neither closure runs once the connection it was about is gone.
	func askToSendSASLCredential(
		sent: @escaping @MainActor () -> Void,
		declined: @escaping @MainActor () -> Void
	)
}

extension SASLCredentialHost {
	/// The name the mechanisms that carry one sign in with.
	var saslUsername: String {
		config.username.nonEmpty ?? config.nickname
	}

	/// The credentials this connection could sign in with right now.
	private var saslCredentialInventory: SASLCredentialInventory {
		SASLCredentialInventory(
			hasClientCertificate: socket?.isConnectedWithClientSideCertificate ?? false,
			externalMechanismDisabled: config.saslAuthenticationDisableExternalMechanism,
			hasPassword: sessionNicknamePassword?.isEmpty == false,
			hasSigningKey: saslSigningKey != nil,
			hasBearerToken: sessionSASLBearerToken?.isEmpty == false
		)
	}

	func saslAvailability(of mechanism: SASLMechanism) -> SASLAvailability {
		SASLPolicy.availability(
			of: mechanism,
			inventory: saslCredentialInventory,
			transport: saslTransportAssurance,
			withholdsAccountCredentials: withholdsAccountCredentials
		)
	}

	/// The mechanisms the user could sign in with, in the order they are
	/// tried, whether or not the "Sign in with SASL" switch is on.
	var usableSASLMechanisms: [SASLMechanism] {
		SASLPolicy.supportedMechanisms(
			inventory: saslCredentialInventory,
			transport: saslTransportAssurance,
			withholdsAccountCredentials: withholdsAccountCredentials,
			preferred: config.saslMechanismPreference,
			onlyPreferred: config.saslUsesOnlyPreferredMechanism
		)
	}
}

/// The `sasl` capability, and the hold an exchange has on `CAP END`.
protocol SASLCapabilityHost: AnyObject {
	/// The mechanisms the server offers right now, as `sasl=` named them.
	var offeredSASLMechanisms: [String]? { get }
	var isSASLAcknowledged: Bool { get }
	/// Asks for the capability on its own, after registration.
	func requestSASLCapability()

	/// Whether `CAP END` is held back for the exchange.
	var holdsNegotiationForSASL: Bool { get }
	/// Lifts the hold without advancing the negotiation.
	func dropNegotiationHoldForSASL()
	func resumeCapabilityNegotiation(_ reason: CapabilityNegotiationHolds)

	func enableCapability(_ capability: CapabilitySet)
	func disableCapability(_ capability: CapabilitySet)
}

/// What ``SASLNegotiator`` needs of the session besides ``SessionContext``,
/// its credentials and its capabilities.
protocol SASLHost: SessionContext, SASLCredentialHost, SASLCapabilityHost {
	var connectionState: SessionConnectionState { get }
	var isTerminating: Bool { get }
	/// The account the server says this connection is signed in to.
	var signedInAccount: String? { get }

	func noteAccountAuthenticated()
	func quit()
	func saslExchangeStatusDidChange()

	/// Applies and stores an edited configuration, as the connection sheet does.
	func saveConfig(_ config: ServerConfig)
	/// Asks for an OAuth token in a secure field. `answer` hears one that was
	/// typed, and nothing otherwise.
	func askForSASLBearerToken(_ answer: @escaping @MainActor (String) -> Void)
}
