// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** `draft/account-registration`: creating an account from the client.

 `REGISTER` and `VERIFY` carry a new password, so they pass the same credential
 gate as SASL `PLAIN`. Before the server's welcome they go out only when the
 server advertises `before-connect`, and then `CAP END` is held until the
 outcome, so a success signs this connection in before registration completes.
 A success saves the password for SASL.

 The password stays in the private state and is dropped with the flow that
 needed it. ``stage`` says where the flow stands without it. */
final class AccountRegistrar: ConnectionScoped {
	/// The longest piece of a server's message shown beside a failure.
	private static let maximumServerMessageLength = 300

	private(set) weak var host: (any AccountRegistrationHost)?
	private var state = AccountRegistrationSession()
	/// Paces the deadlines; tests step their own.
	var clock = TimerClock.continuous

	init(host: any AccountRegistrationHost) {
		self.host = host
	}

	/// Where the flow stands.
	var stage: AccountRegistrationStage {
		state.phase.stage
	}

	/// Who hears the running flow.
	var observer: (@MainActor (AccountRegistrationEvent) -> Void)? {
		state.observer
	}

	/// Whether a success of the running flow has a password to save.
	var savesPassword: Bool {
		state.phase.request != nil
	}

	/// What the menu, the sheet and `/register` offer for this session.
	var availability: AccountRegistrationAvailability {
		guard let host else { return .unavailable(.unsupported) }
		return availability(on: host)
	}

	/// The problems with `request` under the rules known now.
	func problems(in request: AccountRegistrationRequest) -> [AccountRegistrationValidation] {
		guard let host else { return [] }
		return problems(in: request, on: host)
	}

	/** Registers `request`, connecting first when the session is not connected.

	 `observer` hears every step of this one flow and nothing after it ends. */
	func register(
		_ request: AccountRegistrationRequest,
		observer: @escaping @MainActor (AccountRegistrationEvent) -> Void
	) {
		guard let host else { return }

		if case let .unavailable(reason) = availability(on: host) {
			observer(.failed(reason.failure, serverMessage: nil))
			return
		}

		if let problem = problems(in: request, on: host).first {
			observer(.failed(.invalidRequest(problem), serverMessage: nil))
			return
		}

		state.observer = observer
		route(.register(request), on: host)
	}

	/** Sends a verification code.

	 With a flow waiting for its code, the code completes it. Without one it is
	 sent for `account`, or for the current nickname, so an account registered
	 earlier can still be verified; no password is saved then. */
	func verify(
		code: String,
		account: String? = nil,
		observer: (@MainActor (AccountRegistrationEvent) -> Void)? = nil
	) {
		guard let host else { return }

		if let problem = AccountRegistrationValidation.codeProblem(code) {
			(observer ?? state.observer)?(.failed(.invalidRequest(problem), serverMessage: nil))
			return
		}

		switch state.phase {
		case let .awaitingCode(pendingAccount, request, holdsNegotiation):
			if let observer {
				state.observer = observer
			}
			state.codeHold?.stop()
			let command = AccountRegistrationCommand.verify(account: account ?? pendingAccount, code: code, request: request)
			if holdsNegotiation {
				send(command, timing: .beforeConnect, isRetry: false, on: host)
			} else if host.isLoggedIn {
				send(command, timing: .afterWelcome, isRetry: false, on: host)
			} else {
				state.phase = .awaitingWelcome(command, isRetry: false)
			}
		case .idle:
			guard host.connectionState.isConnected else {
				observer?(.failed(.notConnected, serverMessage: nil))
				return
			}
			state.observer = observer
			route(.verify(account: account ?? "*", code: code, request: nil), on: host)
		default:
			observer?(.failed(.alreadyInProgress, serverMessage: nil))
		}
	}

	/// Stops the flow. The server may still finish it; nothing is saved then.
	/// Reports whether there was a flow to stop.
	@discardableResult
	func cancel() -> Bool {
		guard let host, state.phase.isIdle == false else { return false }
		let observer = state.observer
		end(on: host)
		observer?(.cancelled)

		return true
	}

	// MARK: - Connection events

	/// The capability was acknowledged or withdrawn.
	func capabilityChanged(enabled: Bool) {
		guard let host else { return }

		guard enabled else {
			if state.phase.isIdle == false {
				fail(.unsupported, on: host)
			}
			return
		}

		guard case let .awaitingCapability(request) = state.phase, host.isLoggedIn == false else { return }
		sendBeforeWelcome(.register(request), on: host)
	}

	/// The server's welcome arrived: what waited for it goes out now.
	func didReceiveWelcome() {
		guard let host else { return }

		switch state.phase {
		case let .awaitingCapability(request):
			guard host.isCapabilityEnabled(.accountRegistration) else {
				fail(.unsupported, on: host)
				return
			}
			send(.register(request), timing: .afterWelcome, isRetry: false, on: host)
		case let .awaitingWelcome(command, isRetry):
			send(command, timing: .afterWelcome, isRetry: isRetry, on: host)
		case let .awaitingCode(account, request, true):
			state.codeHold?.stop()
			state.phase = .awaitingCode(account: account, request: request, holdsNegotiation: false)
		default:
			break
		}
	}

	/// The connection is gone: a flow still running fails.
	func connectionDidReset() {
		let observer = state.observer
		let wasRunning = state.phase.isIdle == false
		state.reset()
		if wasRunning {
			observer?(.failed(.disconnected, serverMessage: nil))
		}
	}

	func cancelScheduledWork() {
		state.stopTimers()
	}

	// MARK: - Inbound

	/// `REGISTER SUCCESS`, `REGISTER VERIFICATION_REQUIRED` and `VERIFY SUCCESS`.
	func receive(_ message: Message) {
		guard let host, message.params.count >= 2 else { return }
		let status = message.params[0].uppercased()
		let account = message.params[1]
		let serverMessage = message.params.count > 2 ? Self.sanitizedServerMessage(message.params.last ?? "") : ""

		switch status {
		case "SUCCESS":
			complete(account: account, serverMessage: serverMessage, on: host)
		case "VERIFICATION_REQUIRED" where message.remoteCommand == .register:
			requireCode(account: account, serverMessage: serverMessage, on: host)
		default:
			host.printUnclaimedReply(message)
		}
	}

	/** A `FAIL` for `REGISTER`, `VERIFY` or `ACCOUNT_REQUIRED`. Reports whether
	 the flow consumed it; anything else is printed the usual way. */
	func receiveFailure(_ message: Message) -> Bool {
		guard let host, message.remoteCommand == .fail, message.params.count >= 2 else { return false }
		let command = RemoteCommand(wireName: message.params[0])
		let code = message.params[1]
		let serverMessage = Self.sanitizedServerMessage(message.params.last ?? "")

		guard command == .register || command == .verify else {
			guard code == AccountRegistrationReplyCode.accountRequired.rawValue else { return false }
			if host.isCapabilityEnabled(.accountRegistration) {
				host.printDebugInformation(toConsole: String(localized: .AccountRegistration.accountRequiredHint))
			}
			if state.phase.isIdle == false {
				fail(.accountRequired, serverMessage: serverMessage, on: host)
			}
			return false
		}

		guard case let .sent(sentCommand, timing, isRetry) = state.phase else { return false }

		let failure = AccountRegistrationFailure(code: code)
		state.deadline?.stop()

		if failure == .completeConnectionRequired, isRetry == false, host.isLoggedIn == false {
			state.phase = .awaitingWelcome(sentCommand, isRetry: true)
			liftHold(on: host)
		} else if failure == .invalidCode, case let .verify(account, _, request) = sentCommand {
			/* The code can be typed again; the flow stays open for it. */
			awaitCode(account: account, request: request, timing: timing, on: host)
			state.observer?(.failed(failure, serverMessage: serverMessage))
		} else {
			if failure == .accountNameMustBeNickname {
				state.refusesCustomAccountNames = true
			}
			fail(failure, serverMessage: serverMessage, on: host)
		}

		return true
	}

	private static func sanitizedServerMessage(_ text: String) -> String {
		let line = ControlCharacterDisposition.singleLine((text as NSString).stripIRCEffects)
		guard line.count > maximumServerMessageLength else { return line }

		return String(line.prefix(maximumServerMessageLength)) + "…"
	}
}

// MARK: - Rules

private extension AccountRegistrar {
	func availability(on host: any AccountRegistrationHost) -> AccountRegistrationAvailability {
		if host.isBouncerNetwork {
			return .unavailable(.bouncerNetwork)
		}
		if state.phase.isIdle == false {
			return .unavailable(.inFlight)
		}
		guard host.isConnectedOrConnecting else {
			return .availableAfterConnecting
		}
		if host.isAuthenticatedToAccount {
			return .unavailable(.alreadyAuthenticated)
		}
		if host.isCapabilityEnabled(.accountRegistration) {
			return .available(host.offeredAccountRegistration)
		}
		if host.isLoggedIn || host.hasEndedCapabilityNegotiation {
			return .unavailable(.unsupported)
		}

		return .availableAfterConnecting
	}

	func problems(
		in request: AccountRegistrationRequest,
		on host: any AccountRegistrationHost
	) -> [AccountRegistrationValidation] {
		AccountRegistrationValidation.problems(
			in: request,
			values: availability(on: host).values,
			refusesCustomAccountNames: state.refusesCustomAccountNames,
			currentNickname: host.userNickname,
			casefold: host.casefoldNickname
		)
	}
}

// MARK: - Sending

private extension AccountRegistrar {
	/// Decides when `command` can go out on this connection.
	func route(_ command: AccountRegistrationCommand, on host: any AccountRegistrationHost) {
		guard host.isConnectedOrConnecting else {
			guard case let .register(request) = command else {
				fail(.notConnected, on: host)
				return
			}
			state.phase = .awaitingCapability(request)
			host.connectToRegister()
			if host.isConnectedOrConnecting == false {
				fail(.notConnected, on: host)
			}
			return
		}

		if host.isLoggedIn {
			guard host.isCapabilityEnabled(.accountRegistration) else {
				fail(.unsupported, on: host)
				return
			}
			send(command, timing: .afterWelcome, isRetry: false, on: host)
			return
		}

		if host.isCapabilityEnabled(.accountRegistration) {
			sendBeforeWelcome(command, on: host)
		} else if host.hasEndedCapabilityNegotiation {
			fail(.unsupported, on: host)
		} else if case let .register(request) = command {
			state.phase = .awaitingCapability(request)
		} else {
			state.phase = .awaitingWelcome(command, isRetry: false)
		}
	}

	/// Sends `command` with `CAP END` held for its outcome when the server takes
	/// it before the welcome, and queues it for the welcome otherwise.
	func sendBeforeWelcome(_ command: AccountRegistrationCommand, on host: any AccountRegistrationHost) {
		if host.offeredAccountRegistration.beforeConnect, host.hasEndedCapabilityNegotiation == false {
			host.pauseCapabilityNegotiation(.accountRegistration)
			send(command, timing: .beforeConnect, isRetry: false, on: host)
		} else {
			state.phase = .awaitingWelcome(command, isRetry: false)
		}
	}

	func send(
		_ command: AccountRegistrationCommand,
		timing: AccountRegistrationTiming,
		isRetry: Bool,
		on host: any AccountRegistrationHost
	) {
		switch host.registrationCredentialRoute {
		case .allowed:
			write(command, timing: timing, isRetry: isRetry, on: host)
		case let .refused(failure):
			fail(failure, on: host)
		case .needsConsent:
			let pending = AccountRegistrationPhase.awaitingConsent(command, timing: timing, isRetry: isRetry)
			state.phase = pending
			host.askToSendRegistrationCredentials(
				sent: { [weak self] in
					guard let self, let host = self.host, state.phase == pending else { return }
					write(command, timing: timing, isRetry: isRetry, on: host)
				},
				declined: { [weak self] in
					guard let self, let host = self.host, state.phase == pending else { return }
					fail(.credentialsWithheld(.unverifiedCertificate), on: host)
				}
			)
		}
	}

	func write(
		_ command: AccountRegistrationCommand,
		timing: AccountRegistrationTiming,
		isRetry: Bool,
		on host: any AccountRegistrationHost
	) {
		switch command {
		case let .register(request):
			host.send(.register, arguments: [request.wireAccount, request.wireEmail, request.password])
		case let .verify(account, code, _):
			host.send(.verify, arguments: [account, code])
		}

		state.phase = .sent(command, timing: timing, isRetry: isRetry)
		state.deadline?.stop()
		state.deadline = SessionTimer.once(after: AccountRegistrationSession.answerTimeout, clock: clock) { [weak self] in
			self?.answerDidTimeOut()
		}
		state.observer?(.started)
	}

	func answerDidTimeOut() {
		guard let host, state.phase.isIdle == false else { return }
		fail(.timedOut, on: host)
	}
}

// MARK: - Verification codes

private extension AccountRegistrar {
	func requireCode(account: String, serverMessage: String, on host: any AccountRegistrationHost) {
		guard case let .sent(.register(request), timing, _) = state.phase else {
			host.printDebugInformation(
				toConsole: String(localized: .AccountRegistration.verificationRequired(account, serverMessage))
			)
			return
		}

		state.deadline?.stop()
		awaitCode(account: account, request: request, timing: timing, on: host)
		state.observer?(.verificationRequired(account: account, serverMessage: serverMessage))
	}

	/// Waits for the user's code, with `CAP END` held no longer than the server's
	/// registration window allows.
	func awaitCode(
		account: String,
		request: AccountRegistrationRequest?,
		timing: AccountRegistrationTiming,
		on host: any AccountRegistrationHost
	) {
		let holds = timing == .beforeConnect && host.holdsNegotiationForRegistration
		state.phase = .awaitingCode(account: account, request: request, holdsNegotiation: holds)
		guard holds else { return }

		state.codeHold?.stop()
		state.codeHold = SessionTimer.once(after: AccountRegistrationSession.codeHoldTimeout, clock: clock) { [weak self] in
			self?.codeHoldDidExpire()
		}
	}

	/// The user took longer than the server's registration window allows:
	/// registration completes now, and the code goes out after the welcome.
	func codeHoldDidExpire() {
		guard let host, case let .awaitingCode(account, request, true) = state.phase else { return }
		state.phase = .awaitingCode(account: account, request: request, holdsNegotiation: false)
		liftHold(on: host)
	}
}

// MARK: - Ending

private extension AccountRegistrar {
	func complete(account: String, serverMessage: String, on host: any AccountRegistrationHost) {
		guard case let .sent(command, _, _) = state.phase else {
			/* Cancelled, or never asked for by this session: the account is the
			 server's business, but no password goes into the keychain. */
			host.printDebugInformation(toConsole: String(localized: .AccountRegistration.lateSuccessNotSaved(account)))
			host.noteAccountRegistered(account)
			return
		}

		let observer = state.observer
		let request = command.request
		end(on: host)
		host.noteAccountRegistered(account)

		guard let request, matches(account, request: request, on: host) else {
			observer?(.succeeded(account: account, serverMessage: serverMessage, credentialsSaved: false))
			return
		}

		host.saveRegisteredCredentials(account: account, password: request.password) { saved in
			observer?(.succeeded(account: account, serverMessage: serverMessage, credentialsSaved: saved))
		}
	}

	/// Whether the server registered the account that was asked for.
	func matches(
		_ account: String,
		request: AccountRegistrationRequest,
		on host: any AccountRegistrationHost
	) -> Bool {
		let requested = switch request.account {
		case .currentNickname: host.userNickname
		case let .named(name): name
		}

		return host.casefoldNickname(account) == host.casefoldNickname(requested)
	}

	func fail(
		_ failure: AccountRegistrationFailure,
		serverMessage: String? = nil,
		on host: any AccountRegistrationHost
	) {
		let observer = state.observer
		end(on: host)
		observer?(.failed(failure, serverMessage: serverMessage))
	}

	/// Clears the flow and lets registration complete if it was waiting.
	func end(on host: any AccountRegistrationHost) {
		state.stopTimers()
		state.phase = .idle
		state.observer = nil
		liftHold(on: host)
	}

	func liftHold(on host: any AccountRegistrationHost) {
		guard host.holdsNegotiationForRegistration else { return }
		host.resumeCapabilityNegotiation(.accountRegistration)
	}
}
