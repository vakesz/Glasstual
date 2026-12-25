// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	/// How long an unencrypted server has to list its capabilities before the
	/// password goes out anyway. Some servers hold the listing back until their
	/// ident lookup ends, which takes most of this.
	static let capabilityListingTimeout: TimeInterval = 10

	/// Sends the registration lines, or asks first when the server password
	/// cannot go out on this connection as it stands.
	func beginRegistration() {
		guard let password = sessionServerPassword, password.isEmpty == false else {
			sendRegistration(password: nil)
			return
		}
		if permitsCredentialsInClear {
			if isSecured {
				sendRegistration(password: password)
			} else {
				holdRegistrationForCapabilityListing()
			}
			return
		}
		guard mayAskToSendCredentials else {
			reportWithheldCredentials()
			sendRegistration(password: nil)
			return
		}

		/* One question for every credential this connection would carry: the
		 answer is recorded for the host and port, and SASL `PLAIN` reads it. */
		registration.gate = .awaitingCredentialConsent
		sessionCredentials.reportedWithheldCredentials = true
		askToSendCredentials(
			sent: { session in
				guard session.registration.gate == .awaitingCredentialConsent else { return }
				session.sendRegistration(password: session.sessionServerPassword)
			},
			declined: { session in
				guard session.registration.gate == .awaitingCredentialConsent else { return }
				session.printDebugInformation(toConsole: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
				session.sendRegistration(password: nil)
			}
		)
	}

	/** Asks for the capabilities and keeps `PASS` until the answer is here.

	 The listing is where a server offers strict transport security, and the
	 upgrade it asks for has to come before the password is on the wire. `NICK`
	 and `USER` wait too: a server without `CAP` would register the connection
	 before it saw `PASS`. */
	private func holdRegistrationForCapabilityListing() {
		registration.gate = .awaitingCapabilityListing
		requestCapabilityListing()

		let identifier = startup.identifier
		startup.capabilityListingTask = Task { [weak self] in
			guard let clock = self?.startupClock else { return }
			await clock.wait(Self.capabilityListingTimeout)
			guard !Task.isCancelled, let self, startup.identifier == identifier else { return }
			releaseHeldRegistration()
		}
	}

	/// Sends what waited for the capability listing. Does nothing when nothing
	/// waits, or once the connection is on its way out.
	func releaseHeldRegistration() {
		guard registration.gate == .awaitingCapabilityListing,
		      isConnected, !isTerminating, !isQuitting, !isDisconnecting else { return }
		startup.capabilityListingTask?.cancel()
		startup.capabilityListingTask = nil
		sendRegistrationLines(password: sessionServerPassword)
	}

	private func sendRegistration(password: String?) {
		requestCapabilityListing()
		sendRegistrationLines(password: password)
	}

	private func requestCapabilityListing() {
		sendCapability("LS", data: "302")
	}

	private func sendRegistrationLines(password: String?) {
		registration.gate = .sent

		/* What `USER` sends: an empty username or real name falls back to the
		 nickname, and the mode bits are the RFC 2812 ones for invisible and
		 plain. */
		let username = config.username.isEmpty ? config.nickname : config.username
		let realName = config.realName.isEmpty ? config.nickname : config.realName
		let modeSymbols = config.setInvisibleModeOnConnect ? "8" : "0"
		if let password {
			sendPassword(password)
		}
		changeNickname(config.nickname)
		send(.user, arguments: [username, modeSymbols, "*", realName])
	}

	func sendPassword(_ password: String) {
		guard isConnected, password.isEmpty == false else { return }
		send(.pass, arguments: [password])
	}
}
