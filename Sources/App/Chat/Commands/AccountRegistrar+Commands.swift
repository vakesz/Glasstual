// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// What `/register` and `/verify` were asked to do.
nonisolated enum AccountRegistrationCommandRequest: Equatable {
	/// `/register` alone: say what this server accepts.
	case describe
	case cancel
	case register(AccountRegistrationRequest)
	/// An account and an email without a password: the password is asked for
	/// in a secure field, so it never has to be typed on the command line.
	case askPassword(account: AccountRegistrationRequest.AccountName, email: String?)
	case verify(account: String?, code: String)
	case invalidSyntax

	/** Reads the arguments of `/register` or `/verify`.

	 A `/register` request names an account and an email, so a lone `cancel` is
	 never a request; the password is the rest of the line and may hold spaces.
	 Without one, the password is asked for in a secure field. */
	init(command: LocalCommand, arguments: String) {
		var tokenizer = CommandTokenizer(arguments)
		let first = tokenizer.nextToken()

		switch command {
		case .register:
			if first.isEmpty {
				self = .describe
				return
			}
			let second = tokenizer.nextToken()
			let password = String(tokenizer.remainder)
			let account: AccountRegistrationRequest.AccountName = first == "*" ? .currentNickname : .named(first)
			if second.isEmpty, first.caseInsensitiveCompare("cancel") == .orderedSame {
				self = .cancel
			} else if second.isEmpty || first.caseInsensitiveCompare("cancel") == .orderedSame {
				self = .invalidSyntax
			} else if password.isEmpty {
				self = .askPassword(account: account, email: second == "*" ? nil : second)
			} else {
				self = .register(AccountRegistrationRequest(
					account: account,
					email: second == "*" ? nil : second,
					password: password
				))
			}
		case .verify:
			let second = tokenizer.nextToken()
			if first.isEmpty || tokenizer.remainder.isEmpty == false {
				self = .invalidSyntax
			} else if second.isEmpty {
				self = .verify(account: nil, code: first)
			} else {
				self = .verify(account: first, code: second)
			}
		default:
			self = .invalidSyntax
		}
	}
}

extension AccountRegistrar {
	/// Carries out `/register` and `/verify`.
	func perform(_ command: LocalCommand, parsed: ParsedUserCommand) {
		guard let host else { return }

		switch AccountRegistrationCommandRequest(command: command, arguments: parsed.arguments.rest) {
		case .describe:
			printSummary(on: host)
		case .cancel:
			if cancel() == false {
				host.printDebugInformation(toConsole: String(localized: .AccountRegistration.nothingToCancel))
			}
		case let .register(request):
			registerFromTranscript(request, on: host)
		case let .askPassword(account, email):
			askForPassword(account: account, email: email, on: host)
		case let .verify(account, code):
			verify(
				code: code,
				account: account,
				observer: observer ?? transcriptObserver(on: host, savesPassword: savesPassword)
			)
		case .invalidSyntax:
			host.printInvalidSyntaxMessage(for: parsed.command)
		}
	}

	/// The question asking for a new account's password, in a secure field.
	static func passwordRequest(account name: String, connectionName: String) -> AlertRequest {
		AlertRequest(
			title: String(localized: .AccountRegistration.passwordPromptTitle(name)),
			body: String(localized: .AccountRegistration.passwordPromptBody(connectionName)),
			defaultButton: String(localized: .AccountRegistration.passwordPromptRegister),
			alternateButton: PromptStrings.Action.cancel,
			field: .secure(placeholder: String(localized: .AccountRegistration.passwordPromptPlaceholder)),
			keywords: [.default: .submit, .alternate: .cancel]
		)
	}

	/** Asks for the new account's password in a secure field, as an alert or
	 in the conversation the command was typed in, and registers with it. The password goes from the field to
	 the registration and nowhere else: not the transcript, not input history. */
	private func askForPassword(
		account: AccountRegistrationRequest.AccountName,
		email: String?,
		on host: any AccountRegistrationHost
	) {
		let name = account == .currentNickname ? host.userNickname : (AccountRegistrationRequest(
			account: account, email: email, password: ""
		).wireAccount)
		host.askForRegistrationPassword(account: name) { [weak self] password in
			guard let self, let host = self.host else { return }
			registerFromTranscript(
				AccountRegistrationRequest(account: account, email: email, password: password),
				on: host
			)
		}
	}

	private func registerFromTranscript(_ request: AccountRegistrationRequest, on host: any AccountRegistrationHost) {
		host.printDebugInformation(toConsole: String(localized: .AccountRegistration.registeringAccount(
			request.account == .currentNickname ? host.userNickname : request.wireAccount
		)))
		register(request, observer: transcriptObserver(on: host, savesPassword: true))
	}

	/// What `/register` alone prints: the server's rules, or why it cannot.
	private func printSummary(on host: any AccountRegistrationHost) {
		switch availability {
		case let .available(values):
			for line in Self.summary(of: values) {
				host.printDebugInformation(toConsole: line)
			}
		case .availableAfterConnecting:
			host.printDebugInformation(toConsole: String(localized: .AccountRegistration.summaryAfterConnecting))
		case let .unavailable(reason):
			host.printDebugInformation(toConsole: reason.failure.localizedDescription)
		}
	}

	/// The lines that describe a server's registration rules, in order.
	private static func summary(of values: AccountRegistrationCapabilityValues) -> [String] {
		var lines = [String(localized: .AccountRegistration.summaryHeader)]

		lines.append(values.customAccountName
			? String(localized: .AccountRegistration.summaryAnyAccountName)
			: String(localized: .AccountRegistration.summaryNicknameAccountName))
		lines.append(values.emailRequired
			? String(localized: .AccountRegistration.summaryEmailRequired)
			: String(localized: .AccountRegistration.summaryEmailOptional))
		if let minimum = values.minimumPasswordBytes {
			lines.append(String(localized: .AccountRegistration.summaryPasswordMinimum(minimum)))
		}
		if let maximum = values.maximumPasswordBytes {
			lines.append(String(localized: .AccountRegistration.summaryPasswordMaximum(maximum)))
		}
		if values.beforeConnect {
			lines.append(String(localized: .AccountRegistration.summaryBeforeConnect))
		}
		lines.append(String(localized: .AccountRegistration.summaryUsage))

		return lines
	}

	/** Prints a command-started flow into the server console.

	 `savesPassword` says whether a success stores a password: a `/verify` for
	 an account registered earlier has none to store. */
	private func transcriptObserver(
		on host: any AccountRegistrationHost,
		savesPassword: Bool
	) -> @MainActor (AccountRegistrationEvent) -> Void {
		{ [weak host] event in
			guard let host else { return }

			switch event {
			case .started:
				break
			case let .verificationRequired(account, serverMessage):
				if serverMessage.isEmpty == false {
					host.printDebugInformation(toConsole: String(localized: .AccountRegistration.serverMessage(serverMessage)))
				}
				host.printDebugInformation(
					toConsole: String(localized: .AccountRegistration.verificationRequiredCommandHint(account))
				)
			case let .succeeded(account, _, credentialsSaved):
				let text = if credentialsSaved {
					String(localized: .AccountRegistration.registeredAndSaved(account))
				} else if savesPassword {
					String(localized: .AccountRegistration.registeredNotSaved(account))
				} else {
					String(localized: .AccountRegistration.verifiedWithoutPassword(account))
				}
				host.printDebugInformation(toConsole: text)
			case let .failed(failure, serverMessage):
				host.printDebugInformation(toConsole: String(localized: .AccountRegistration.registrationFailed(
					failure.localizedDescription
				)))
				if let serverMessage, serverMessage.isEmpty == false {
					host.printDebugInformation(toConsole: String(localized: .AccountRegistration.serverMessage(serverMessage)))
				}
			case .cancelled:
				host.printDebugInformation(toConsole: String(localized: .AccountRegistration.registrationCancelled))
			}
		}
	}
}
