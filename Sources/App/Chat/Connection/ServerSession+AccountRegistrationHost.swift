// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// What ``AccountRegistrar`` reads from the session, and what a registered
/// account leaves behind in it.
extension ServerSession: AccountRegistrationHost {
	var offeredAccountRegistration: AccountRegistrationCapabilityValues {
		AccountRegistrationCapabilityValues(
			capabilityValues: capabilityNegotiation.offeredCapabilities[AccountRegistrationCapabilityValues.capabilityName] ?? []
		)
	}

	var isAuthenticatedToAccount: Bool {
		isCapabilityEnabled(.isIdentifiedWithSASL) || startup.authentication == .confirmed || myself?.account != nil
	}

	var hasEndedCapabilityNegotiation: Bool {
		capabilityNegotiation.endSent
	}

	var holdsNegotiationForRegistration: Bool {
		capabilityNegotiation.holds.contains(.accountRegistration)
	}

	func connectToRegister() {
		connect()
	}

	/** The credential gate, in the order SASL `PLAIN` asks it.

	 The user asked to register, so a certificate nobody checked is a question
	 for them even when a password was already withheld once this session. */
	var registrationCredentialRoute: RegistrationCredentialRoute {
		if sessionCredentials.withholdsAccountCredentials {
			return .refused(.credentialsWithheld(.unconfiguredHost))
		}
		if isBouncerNetwork {
			return .refused(.unsupportedOnBouncerNetwork)
		}
		if permitsCredentialsInClear {
			return .allowed
		}
		guard isSecured, socket?.certificateAssurance == .unverified, hasCredentialConsent == false else {
			return .refused(.credentialsWithheld(isSecured ? .unverifiedCertificate : .plaintext))
		}

		return .needsConsent
	}

	func askToSendRegistrationCredentials(
		sent: @escaping @MainActor () -> Void,
		declined: @escaping @MainActor () -> Void
	) {
		askToSendCredentials(sent: { _ in sent() }, declined: { _ in declined() })
	}

	func askForRegistrationPassword(account name: String, register: @escaping @MainActor (String) -> Void) {
		requestAnswer(
			AccountRegistrar.passwordRequest(account: name, connectionName: config.connectionName),
			boundToConnection: false,
			unattended: .alternate
		) { _, answer in
			guard answer.response == .default, let password = answer.text, password.isEmpty == false else { return }
			register(password)
		}
	}

	func printUnclaimedReply(_ message: Message) {
		if applyMessageRules(to: message) {
			printReply(message)
		}
	}

	func noteAccountRegistered(_ account: String) {
		if let myself {
			modify(myself) { $0.account = account }
		}
		noteAccountAuthenticated()
	}

	/// The account becomes the SASL name when it differs from the one the
	/// configuration would send.
	func saveRegisteredCredentials(account: String, password: String, completion: @escaping @MainActor (Bool) -> Void) {
		var edited = config
		edited.usesSASL = true
		edited.pendingNicknamePassword = .unchanged
		let configuredAccount = edited.username.nonEmpty ?? edited.nickname
		if casefoldNickname(configuredAccount) != casefoldNickname(account) {
			edited.username = account
		}
		updateConfig(edited)

		let item = config.nicknamePasswordKeychainItem
		environment.services.credentialPersistence.persist(
			[item: .set(password)],
			onSuccess: { [weak self] committed in
				self?.sessionCredentials.apply(committed)
				completion(true)
			},
			onFailure: { _ in completion(false) }
		)
	}
}
