// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** `draft/account-registration`: creating an account from the client.

 `REGISTER` and `VERIFY` carry a new password, so they pass the same credential
 gate as SASL `PLAIN`. Before the server's welcome they go out only when the
 server advertises `before-connect`, and then `CAP END` is held until the
 outcome, so a success signs this connection in before registration completes.
 A success saves the password for SASL. */
extension ServerSession {
	/// The server's rules, from what the current offer says.
	var accountRegistrationValues: AccountRegistrationCapabilityValues {
		AccountRegistrationCapabilityValues(
			capabilityValues: capabilityNegotiation.offeredCapabilities[AccountRegistrationCapabilityValues.capabilityName] ?? []
		)
	}

	/// Whether this connection is signed in to an account.
	var isAuthenticatedToAccount: Bool {
		isCapabilityEnabled(.isIdentifiedWithSASL) || startup.authentication == .confirmed || myself?.account != nil
	}

	/// What the menu, the sheet and `/register` offer for this session.
	var accountRegistrationAvailability: AccountRegistrationAvailability {
		if config.bouncerNetwork != nil {
			return .unavailable(.bouncerNetwork)
		}
		if accountRegistration.phase.isIdle == false {
			return .unavailable(.inFlight)
		}
		guard isConnected || isConnecting else {
			return .availableAfterConnecting
		}
		if isAuthenticatedToAccount {
			return .unavailable(.alreadyAuthenticated)
		}
		if isCapabilityEnabled(.accountRegistration) {
			return .available(accountRegistrationValues)
		}
		if isLoggedIn || capabilityNegotiation.endSent {
			return .unavailable(.unsupported)
		}

		return .availableAfterConnecting
	}

	/// The problems with `request` under the rules known now.
	func accountRegistrationProblems(in request: AccountRegistrationRequest) -> [AccountRegistrationValidation] {
		AccountRegistrationValidation.problems(
			in: request,
			values: accountRegistrationAvailability.values,
			refusesCustomAccountNames: accountRegistration.refusesCustomAccountNames,
			currentNickname: userNickname,
			casefold: casefoldNickname
		)
	}

	/** Registers `request`, connecting first when the session is not connected.

	 `observer` hears every step of this one flow and nothing after it ends. */
	func registerAccount(
		_ request: AccountRegistrationRequest,
		observer: @escaping @MainActor (AccountRegistrationEvent) -> Void
	) {
		let availability = accountRegistrationAvailability

		if case let .unavailable(reason) = availability {
			observer(.failed(Self.failure(for: reason), serverMessage: nil))
			return
		}

		if let problem = accountRegistrationProblems(in: request).first {
			observer(.failed(.invalidRequest(problem), serverMessage: nil))
			return
		}

		accountRegistration.observer = observer
		routeAccountRegistration(.register(request))
	}

	/** Sends a verification code.

	 With a flow waiting for its code, the code completes it. Without one it is
	 sent for `account`, or for the current nickname, so an account registered
	 earlier can still be verified; no password is saved then. */
	func verifyAccount(
		code: String,
		account: String? = nil,
		observer: (@MainActor (AccountRegistrationEvent) -> Void)? = nil
	) {
		if let problem = AccountRegistrationValidation.codeProblem(code) {
			(observer ?? accountRegistration.observer)?(.failed(.invalidRequest(problem), serverMessage: nil))
			return
		}

		switch accountRegistration.phase {
		case let .awaitingCode(pendingAccount, request, holdsNegotiation):
			if let observer {
				accountRegistration.observer = observer
			}
			accountRegistration.codeHold?.stop()
			let command = AccountRegistrationCommand.verify(account: account ?? pendingAccount, code: code, request: request)
			if holdsNegotiation {
				sendAccountRegistrationCommand(command, timing: .beforeConnect, isRetry: false)
			} else if isLoggedIn {
				sendAccountRegistrationCommand(command, timing: .afterWelcome, isRetry: false)
			} else {
				accountRegistration.phase = .awaitingWelcome(command, isRetry: false)
			}
		case .idle:
			guard isConnected else {
				observer?(.failed(.notConnected, serverMessage: nil))
				return
			}
			accountRegistration.observer = observer
			routeAccountRegistration(.verify(account: account ?? "*", code: code, request: nil))
		default:
			observer?(.failed(.alreadyInProgress, serverMessage: nil))
		}
	}

	/// Stops the flow. The server may still finish it; nothing is saved then.
	/// Reports whether there was a flow to stop.
	@discardableResult
	func cancelAccountRegistration() -> Bool {
		guard accountRegistration.phase.isIdle == false else { return false }
		let observer = accountRegistration.observer
		endAccountRegistration()
		observer?(.cancelled)

		return true
	}

	// MARK: - Connection hooks

	/// The capability was acknowledged or withdrawn.
	func noteAccountRegistrationCapability(enabled: Bool) {
		guard enabled else {
			if accountRegistration.phase.isIdle == false {
				failAccountRegistration(.unsupported)
			}
			return
		}

		guard case let .awaitingCapability(request) = accountRegistration.phase, isLoggedIn == false else { return }

		if accountRegistrationValues.beforeConnect, capabilityNegotiation.endSent == false {
			pauseCapabilityNegotiation(.accountRegistration)
			sendAccountRegistrationCommand(.register(request), timing: .beforeConnect, isRetry: false)
		} else {
			accountRegistration.phase = .awaitingWelcome(.register(request), isRetry: false)
		}
	}

	/// The server's welcome arrived: what waited for it goes out now.
	func accountRegistrationDidReceiveWelcome() {
		switch accountRegistration.phase {
		case let .awaitingCapability(request):
			guard isCapabilityEnabled(.accountRegistration) else {
				failAccountRegistration(.unsupported)
				return
			}
			sendAccountRegistrationCommand(.register(request), timing: .afterWelcome, isRetry: false)
		case let .awaitingWelcome(command, isRetry):
			sendAccountRegistrationCommand(command, timing: .afterWelcome, isRetry: isRetry)
		case let .awaitingCode(account, request, true):
			accountRegistration.codeHold?.stop()
			accountRegistration.phase = .awaitingCode(account: account, request: request, holdsNegotiation: false)
		default:
			break
		}
	}

	/// The connection is gone: a flow still running fails.
	func accountRegistrationConnectionDidReset() {
		let observer = accountRegistration.observer
		let wasRunning = accountRegistration.phase.isIdle == false
		accountRegistration.reset()
		if wasRunning {
			observer?(.failed(.disconnected, serverMessage: nil))
		}
	}

	// MARK: - Timers

	func onAccountRegistrationDeadline() {
		guard accountRegistration.phase.isIdle == false else { return }
		failAccountRegistration(.timedOut)
	}
}

// MARK: - Flow

private extension ServerSession {
	static func failure(for reason: AccountRegistrationUnavailability) -> AccountRegistrationFailure {
		switch reason {
		case .alreadyAuthenticated: .alreadyAuthenticated
		case .unsupported: .unsupported
		case .bouncerNetwork: .unsupportedOnBouncerNetwork
		case .inFlight: .alreadyInProgress
		}
	}

	/// Decides when `command` can go out on this connection.
	func routeAccountRegistration(_ command: AccountRegistrationCommand) {
		guard isConnected || isConnecting else {
			guard case let .register(request) = command else {
				failAccountRegistration(.notConnected)
				return
			}
			accountRegistration.phase = .awaitingCapability(request)
			connect()
			if isConnecting == false, isConnected == false {
				failAccountRegistration(.notConnected)
			}
			return
		}

		if isLoggedIn {
			guard isCapabilityEnabled(.accountRegistration) else {
				failAccountRegistration(.unsupported)
				return
			}
			sendAccountRegistrationCommand(command, timing: .afterWelcome, isRetry: false)
			return
		}

		if isCapabilityEnabled(.accountRegistration) {
			if accountRegistrationValues.beforeConnect, capabilityNegotiation.endSent == false {
				pauseCapabilityNegotiation(.accountRegistration)
				sendAccountRegistrationCommand(command, timing: .beforeConnect, isRetry: false)
			} else {
				accountRegistration.phase = .awaitingWelcome(command, isRetry: false)
			}
		} else if capabilityNegotiation.endSent {
			failAccountRegistration(.unsupported)
		} else if case let .register(request) = command {
			accountRegistration.phase = .awaitingCapability(request)
		} else {
			accountRegistration.phase = .awaitingWelcome(command, isRetry: false)
		}
	}

	/** The credential gate, in the order SASL `PLAIN` asks it.

	 The user asked to register, so a certificate nobody checked is a question
	 for them even when a password was already withheld once this session. */
	func sendAccountRegistrationCommand(
		_ command: AccountRegistrationCommand,
		timing: AccountRegistrationTiming,
		isRetry: Bool
	) {
		if sessionCredentials.withholdsAccountCredentials {
			failAccountRegistration(.credentialsWithheld(.unconfiguredHost))
			return
		}
		if config.bouncerNetwork != nil {
			failAccountRegistration(.unsupportedOnBouncerNetwork)
			return
		}
		if permitsCredentialsInClear {
			writeAccountRegistrationCommand(command, timing: timing, isRetry: isRetry)
			return
		}
		guard isSecured, socket?.certificateAssurance == .unverified, hasCredentialConsent == false else {
			failAccountRegistration(.credentialsWithheld(isSecured ? .unverifiedCertificate : .plaintext))
			return
		}

		let pending = AccountRegistrationPhase.awaitingConsent(command, timing: timing, isRetry: isRetry)
		accountRegistration.phase = pending
		askToSendCredentials(
			sent: { session in
				guard session.accountRegistration.phase == pending else { return }
				session.writeAccountRegistrationCommand(command, timing: timing, isRetry: isRetry)
			},
			declined: { session in
				guard session.accountRegistration.phase == pending else { return }
				session.failAccountRegistration(.credentialsWithheld(.unverifiedCertificate))
			}
		)
	}

	func writeAccountRegistrationCommand(
		_ command: AccountRegistrationCommand,
		timing: AccountRegistrationTiming,
		isRetry: Bool
	) {
		switch command {
		case let .register(request):
			send(.register, arguments: [request.wireAccount, request.wireEmail, request.password])
		case let .verify(account, code, _):
			send(.verify, arguments: [account, code])
		}

		accountRegistration.phase = .sent(command, timing: timing, isRetry: isRetry)
		accountRegistration.deadline?.stop()
		accountRegistration.deadline = SessionTimer.once(
			after: AccountRegistrationSession.answerTimeout,
			clock: accountRegistration.clock
		) { [weak self] in
			self?.onAccountRegistrationDeadline()
		}
		accountRegistration.observer?(.started)
	}
}

// MARK: - Ending

extension ServerSession {
	func failAccountRegistration(_ failure: AccountRegistrationFailure, serverMessage: String? = nil) {
		let observer = accountRegistration.observer
		endAccountRegistration()
		observer?(.failed(failure, serverMessage: serverMessage))
	}

	/// Clears the flow and lets registration complete if it was waiting.
	func endAccountRegistration() {
		accountRegistration.stopTimers()
		accountRegistration.phase = .idle
		accountRegistration.observer = nil
		liftAccountRegistrationHold()
	}

	func liftAccountRegistrationHold() {
		guard capabilityNegotiation.holds.contains(.accountRegistration) else { return }
		resumeCapabilityNegotiation(.accountRegistration)
	}
}
