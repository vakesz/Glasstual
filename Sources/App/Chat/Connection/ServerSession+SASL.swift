// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CryptoKit
import Foundation

// MARK: - Choosing a mechanism

/// The SASL half of capability negotiation: which mechanism is chosen, when
/// the exchange starts, and what happens when the server refuses one.
extension ServerSession {
	/** The key ECDSA signs with: an unflushed edit if there is one, and
	 otherwise the keychain snapshot the connection loaded. Nil when none is
	 configured, when the stored value is not a P-256 key, and when the
	 connection went to a host outside the network's configured servers —
	 naming the account to one is what the password rules already refuse. */
	var saslSigningKey: P256.Signing.PrivateKey? {
		guard sessionCredentials.withholdsAccountCredentials == false else { return nil }
		let stored = config.pendingSASLSigningKey.value(
			orStored: sessionCredentials.password(for: config.saslSigningKeyKeychainItem)
		)

		return stored.flatMap(ECDSASigningKey.privateKey(fromStored:))
	}

	/// The credentials this connection could sign in with right now.
	var saslCredentialInventory: SASLCredentialInventory {
		SASLCredentialInventory(
			hasClientCertificate: socket?.isConnectedWithClientSideCertificate ?? false,
			externalMechanismDisabled: config.saslAuthenticationDisableExternalMechanism,
			hasPassword: sessionNicknamePassword?.isEmpty == false,
			hasSigningKey: saslSigningKey != nil,
			hasBearerToken: sessionSASLBearerToken?.isEmpty == false
		)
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

	func saslAvailability(of mechanism: SASLMechanism) -> SASLAvailability {
		SASLPolicy.availability(
			of: mechanism,
			inventory: saslCredentialInventory,
			transport: saslTransportAssurance,
			withholdsAccountCredentials: sessionCredentials.withholdsAccountCredentials
		)
	}

	private var supportedSASLMechanisms: [SASLMechanism] {
		guard config.usesSASL else { return [] }
		return SASLPolicy.supportedMechanisms(
			inventory: saslCredentialInventory,
			transport: saslTransportAssurance,
			withholdsAccountCredentials: sessionCredentials.withholdsAccountCredentials,
			preferred: config.saslMechanismPreference,
			onlyPreferred: config.saslUsesOnlyPreferredMechanism
		)
	}

	/// What the exchange may try: what registration supports, or during a
	/// re-authentication the one mechanism asked for or what the user may use.
	private var candidateSASLMechanisms: [SASLMechanism] {
		switch sasl.exchange?.phase ?? .registration {
		case .registration: supportedSASLMechanisms
		case let .reauthentication(_, explicit): explicit.map { [$0] } ?? reauthenticationSASLMechanisms
		}
	}

	func nextSASLMechanism(from offered: [String]) -> SASLMechanism? {
		SASLPolicy.nextMechanism(
			from: candidateSASLMechanisms,
			offered: offered,
			tried: sasl.triedMechanisms
		)
	}

	func selectSASLMechanism(fromOffered mechanisms: [String]) -> Bool {
		sasl.offeredMechanisms = mechanisms
		guard let mechanism = nextSASLMechanism(from: mechanisms) else {
			sasl.endExchange()
			return false
		}
		sasl.begin(mechanism, phase: .registration)
		return true
	}
}

// MARK: - Running the exchange

extension ServerSession {
	/// Names the chosen mechanism to the server and waits for its answer.
	func startSASLExchange() {
		guard let mechanism = sasl.exchange?.mechanism else { return }
		sasl.exchange?.isRunning = true
		startSASLTimeoutTimer()
		sendCapabilityAuthenticate(mechanism.wireName)
	}

	func sendSASLIdentificationRequest() -> Bool {
		guard isCapabilityEnabled(.isIdentifiedWithSASL) == false,
		      sasl.isNegotiating == false, sasl.exchange != nil
		else {
			return false
		}
		startSASLExchange()
		return true
	}

	/// Moves on to the next mechanism the server offers and the session has not
	/// tried, in the same phase as the refused one.
	func retrySASLNegotiation() -> Bool {
		guard let refused = sasl.exchange else { return false }
		if sasl.triedMechanisms.contains(refused.mechanism) == false {
			sasl.triedMechanisms.append(refused.mechanism)
		}
		guard let mechanism = nextSASLMechanism(from: sasl.offeredMechanisms ?? []) else {
			return false
		}
		sasl.begin(mechanism, phase: refused.phase)
		startSASLExchange()
		return true
	}

	/** Bounds the wait for the server's next word in the SASL exchange.

	 `AUTHENTICATE` has no reply the protocol obliges the server to send, so a
	 server that acknowledges `sasl` and then says nothing leaves capability
	 negotiation paused with `CAP END` unsent. Registration stalls until the
	 240-second retry timer takes the whole connection down, which reads as the
	 network being broken rather than as authentication failing.

	 Armed once per round rather than once per exchange. SCRAM is three
	 challenges, each of which the session answers and then waits again; one
	 timer for the whole exchange would leave the last round only what the
	 first had not spent, and abort a slow but working login partway. */
	func startSASLTimeoutTimer() {
		sasl.timeoutTimer.stop()
		sasl.timeoutTimer.start(SASLPolicy.timeout, repeats: false)
	}

	func stopSASLTimeoutTimer() {
		sasl.timeoutTimer.stop()
	}

	/// Gives up on the exchange and lets negotiation finish. `disconnectOnSASLFailure`
	/// still decides whether that means carrying on unauthenticated or quitting,
	/// because a timeout is a failure to authenticate like any other.
	func onSASLTimeoutTimer() {
		stopSASLTimeoutTimer()
		abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.timedOut)
	}
}

// MARK: - Ending the exchange

extension ServerSession {
	func abortSASLNegotiation(reason: String) {
		guard sasl.isNegotiating else { return }
		printDebugInformation(toConsole: reason)
		sendCapabilityAuthenticate("*")
		finishSASLNegotiation(failed: true)
	}

	func finishSASLNegotiation(failed: Bool) {
		stopSASLTimeoutTimer()
		let ended = sasl.endExchange()
		if let ended, case let .reauthentication(wasIdentified, _) = ended.phase {
			finishSASLReauthentication(failed: failed, wasIdentified: wasIdentified, mechanism: ended.mechanism)
			return
		}
		if failed == false, let mechanism = ended?.mechanism {
			setSASLExchangeStatus(.succeeded(account: identity.account, mechanism: mechanism))
		} else {
			setSASLExchangeStatus(.idle)
		}
		if failed {
			disableCapability(.isIdentifiedWithSASL)
			/* Disconnecting is a registration rule: a registered connection that
			 loses SASL (a CAP DEL mid-exchange, say) keeps running. */
			if config.disconnectOnSASLFailure, isLoggedIn == false {
				printDebugInformation(String(localized: .IRC.saslAuthenticationFailedDisconnecting))
				quit()
				return
			}
		}
		resumeCapabilityNegotiation(.sasl)
	}

	func resetSASLNegotiation() {
		stopSASLTimeoutTimer()
		/* An exchange that ends here no longer holds `CAP END` back. A caller
		 still negotiating advances the negotiation itself. */
		capabilityNegotiation.holds.remove(.sasl)
		sasl.endExchange()
		sasl.pendingReauthentication = nil
		disableCapability(.isIdentifiedWithSASL)
		setSASLExchangeStatus(.idle)
	}
}
