// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The longest piece of a server's message shown beside a failure.
private let maximumServerMessageLength = 300

// MARK: - Inbound

/// What the server answers to `REGISTER` and `VERIFY`, and what a success leaves behind.
extension ServerSession {
	/// `REGISTER SUCCESS`, `REGISTER VERIFICATION_REQUIRED` and `VERIFY SUCCESS`.
	func receiveAccountRegistrationReply(_ message: Message) {
		guard message.params.count >= 2 else { return }
		let status = message.params[0].uppercased()
		let account = message.params[1]
		let serverMessage = message.params.count > 2 ? Self.sanitizedServerMessage(message.params.last ?? "") : ""

		switch status {
		case "SUCCESS":
			completeAccountRegistration(account: account, serverMessage: serverMessage)
		case "VERIFICATION_REQUIRED" where message.remoteCommand == .register:
			requireVerificationCode(account: account, serverMessage: serverMessage)
		default:
			if applyMessageRules(to: message) {
				printReply(message)
			}
		}
	}

	/** A `FAIL` for `REGISTER`, `VERIFY` or `ACCOUNT_REQUIRED`. Reports whether
	 the flow consumed it; anything else is printed the usual way. */
	func receiveAccountRegistrationFailure(_ message: Message) -> Bool {
		guard message.remoteCommand == .fail, message.params.count >= 2 else { return false }
		let command = RemoteCommand(wireName: message.params[0])
		let code = message.params[1]
		let serverMessage = Self.sanitizedServerMessage(message.params.last ?? "")

		guard command == .register || command == .verify else {
			guard code == AccountRegistrationReplyCode.accountRequired.rawValue else { return false }
			printDebugInformation(toConsole: String(localized: .AccountRegistration.accountRequiredHint))
			if accountRegistration.phase.isIdle == false {
				failAccountRegistration(.accountRequired, serverMessage: serverMessage)
			}
			return false
		}

		guard case let .sent(sentCommand, timing, isRetry) = accountRegistration.phase else { return false }

		let failure = AccountRegistrationFailure(code: code)
		accountRegistration.deadline?.stop()

		if failure == .completeConnectionRequired, isRetry == false, isLoggedIn == false {
			accountRegistration.phase = .awaitingWelcome(sentCommand, isRetry: true)
			liftAccountRegistrationHold()
		} else if failure == .invalidCode, case let .verify(account, _, request) = sentCommand {
			/* The code can be typed again; the flow stays open for it. */
			let holds = timing == .beforeConnect && capabilityNegotiation.holds.contains(.accountRegistration)
			accountRegistration.phase = .awaitingCode(account: account, request: request, holdsNegotiation: holds)
			if holds {
				startAccountRegistrationCodeHold()
			}
			accountRegistration.observer?(.failed(failure, serverMessage: serverMessage))
		} else {
			if failure == .accountNameMustBeNickname {
				accountRegistration.refusesCustomAccountNames = true
			}
			failAccountRegistration(failure, serverMessage: serverMessage)
		}

		return true
	}

	private static func sanitizedServerMessage(_ text: String) -> String {
		let line = ControlCharacterDisposition.singleLine((text as NSString).stripIRCEffects)
		guard line.count > maximumServerMessageLength else { return line }

		return String(line.prefix(maximumServerMessageLength)) + "…"
	}
}

// MARK: - Verification codes

extension ServerSession {
	/// The user took longer than the server's registration window allows:
	/// registration completes now, and the code goes out after the welcome.
	func onAccountRegistrationCodeHoldExpired() {
		guard case let .awaitingCode(account, request, true) = accountRegistration.phase else { return }
		accountRegistration.phase = .awaitingCode(account: account, request: request, holdsNegotiation: false)
		liftAccountRegistrationHold()
	}

	private func requireVerificationCode(account: String, serverMessage: String) {
		guard case let .sent(.register(request), timing, _) = accountRegistration.phase else {
			printDebugInformation(toConsole: String(localized: .AccountRegistration.verificationRequired(account, serverMessage)))
			return
		}

		accountRegistration.deadline?.stop()
		let holds = timing == .beforeConnect && capabilityNegotiation.holds.contains(.accountRegistration)
		accountRegistration.phase = .awaitingCode(account: account, request: request, holdsNegotiation: holds)
		if holds {
			startAccountRegistrationCodeHold()
		}
		accountRegistration.observer?(.verificationRequired(account: account, serverMessage: serverMessage))
	}

	private func startAccountRegistrationCodeHold() {
		accountRegistration.codeHold?.stop()
		accountRegistration.codeHold = SessionTimer.once(
			after: AccountRegistrationSession.codeHoldTimeout,
			clock: accountRegistration.clock
		) { [weak self] in
			self?.onAccountRegistrationCodeHoldExpired()
		}
	}
}

// MARK: - Completion

private extension ServerSession {
	func completeAccountRegistration(account: String, serverMessage: String) {
		guard case let .sent(command, _, _) = accountRegistration.phase else {
			/* Cancelled, or never asked for by this session: the account is the
			 server's business, but no password goes into the keychain. */
			printDebugInformation(toConsole: String(localized: .AccountRegistration.lateSuccessNotSaved(account)))
			noteAccountRegistered(account)
			return
		}

		let observer = accountRegistration.observer
		let request = command.request
		endAccountRegistration()
		noteAccountRegistered(account)

		guard let request, accountMatches(account, request: request) else {
			observer?(.succeeded(account: account, serverMessage: serverMessage, credentialsSaved: false))
			return
		}

		saveRegisteredCredentials(account: account, password: request.password) { saved in
			observer?(.succeeded(account: account, serverMessage: serverMessage, credentialsSaved: saved))
		}
	}

	/// Whether the server registered the account that was asked for.
	func accountMatches(_ account: String, request: AccountRegistrationRequest) -> Bool {
		let requested = switch request.account {
		case .currentNickname: userNickname
		case let .named(name): name
		}

		return casefoldNickname(account) == casefoldNickname(requested)
	}

	/// The connection is signed in to `account`, as if by SASL.
	func noteAccountRegistered(_ account: String) {
		if let myself {
			modify(myself) { $0.account = account }
		}
		noteAccountAuthenticated()
	}

	/** Saves the new password for SASL and signs in with it from now on.

	 The account becomes the SASL name when it differs from the one the
	 configuration would send. `completion` hears whether the keychain took it. */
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
