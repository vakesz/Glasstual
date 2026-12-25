// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// What a `/sasl` line asks for.
enum SASLCommandRequest: Equatable {
	case status
	/// `nil` is Automatic. `only` stops the session falling back to other mechanisms.
	case mechanism(SASLMechanism?, only: Bool)
	/// The name typed after `mechanism` is not one the session speaks.
	case unknownMechanism(String)
	case setToken(String)
	/// `token` alone: the token is asked for in a secure field, so it never
	/// has to be typed on the command line.
	case askToken
	case clearToken
	/// Sign in again now, with one mechanism or with the usual order.
	case authenticate(SASLMechanism?)
	case invalid

	init(_ arguments: CommandArguments) {
		var arguments = arguments
		switch arguments.next().lowercased() {
		case "", "status":
			self = arguments.isEmpty ? .status : .invalid
		case "mechanism":
			self = Self.mechanismRequest(&arguments)
		case "auth":
			let name = arguments.next()
			guard arguments.isEmpty else {
				self = .invalid
				return
			}
			if name.isEmpty {
				self = .authenticate(nil)
			} else if let mechanism = SASLMechanism(wireName: name) {
				self = .authenticate(mechanism)
			} else {
				self = .unknownMechanism(name)
			}
		case "token":
			let token = arguments.next()
			guard arguments.isEmpty else {
				self = .invalid
				return
			}
			guard token.isEmpty == false else {
				self = .askToken
				return
			}
			self = token.lowercased() == "clear" ? .clearToken : .setToken(token)
		default:
			self = .invalid
		}
	}

	private static func mechanismRequest(_ arguments: inout CommandArguments) -> SASLCommandRequest {
		let name = arguments.next()
		let modifier = arguments.next().lowercased()
		guard name.isEmpty == false, arguments.isEmpty, modifier.isEmpty || modifier == "only" else {
			return .invalid
		}
		if name.caseInsensitiveCompare("automatic") == .orderedSame {
			return modifier.isEmpty ? .mechanism(nil, only: false) : .invalid
		}
		guard let mechanism = SASLMechanism(wireName: name) else {
			return .unknownMechanism(name)
		}
		return .mechanism(mechanism, only: modifier == "only")
	}
}

extension SASLNegotiator {
	func perform(_ parsed: ParsedUserCommand, on host: any SASLHost) {
		switch SASLCommandRequest(parsed.arguments) {
		case .status:
			for line in statusLines(on: host) {
				host.printDebugInformation(toConsole: line)
			}
		case let .mechanism(mechanism, only):
			setMechanismPreference(mechanism, only: only, on: host)
		case let .unknownMechanism(name):
			let names = SASLMechanism.defaultOrder.map(\.wireName).joined(separator: ", ")
			host.printDebugInformation(toConsole: String(localized: .IRC.saslMechanismUnknown(name, names)))
		case let .setToken(token):
			setBearerToken(token, on: host)
		case .askToken:
			askForBearerToken(on: host)
		case .clearToken:
			storeBearerToken(.cleared, on: host)
			host.printDebugInformation(toConsole: String(localized: .IRC.saslTokenCleared))
		case let .authenticate(mechanism):
			if let refusal = beginReauthentication(using: mechanism) {
				report(refusal, on: host)
			}
		case .invalid:
			host.printInvalidSyntaxMessage(for: parsed.command)
		}
	}

	/// The question asking for an OAuth token, in a secure field.
	static func bearerTokenRequest(connectionName: String) -> AlertRequest {
		AlertRequest(
			title: String(localized: .IRC.saslTokenPromptTitle(connectionName)),
			body: String(localized: .IRC.saslTokenPromptBody),
			defaultButton: String(localized: .IRC.saslTokenPromptSave),
			alternateButton: PromptStrings.Action.cancel,
			field: .secure(placeholder: String(localized: .IRC.saslTokenPromptPlaceholder)),
			keywords: [.default: .submit, .alternate: .cancel]
		)
	}

	/** Asks for an OAuth token in a secure field, as an alert or in the
	 conversation the command was typed in, and saves it. The token goes from
	 the field to the keychain and nowhere else. */
	private func askForBearerToken(on host: any SASLHost) {
		host.askForSASLBearerToken { [weak self, weak host] token in
			guard let host else { return }
			self?.setBearerToken(token, on: host)
		}
	}

	private func setBearerToken(_ token: String, on host: any SASLHost) {
		guard OAuthBearerClient.isValidToken(token) else {
			host.printDebugInformation(toConsole: String(localized: .IRC.saslTokenInvalid))
			return
		}
		storeBearerToken(.set(token), on: host)
		host.printDebugInformation(toConsole: String(localized: .IRC.saslTokenSaved))
	}

	/// Hands the token to the keychain through the same path the connection
	/// sheet uses. It is never printed, logged or kept in input history.
	private func storeBearerToken(_ edit: PendingKeychainSecret, on host: any SASLHost) {
		var config = host.config
		config.pendingSASLBearerToken = edit
		host.saveConfig(config)
	}

	/// Writes the preference the way the connection sheet does, so it persists
	/// and reaches the next authentication.
	private func setMechanismPreference(_ mechanism: SASLMechanism?, only: Bool, on host: any SASLHost) {
		var config = host.config
		config.saslMechanismPreference = mechanism
		config.saslUsesOnlyPreferredMechanism = mechanism != nil && only
		host.saveConfig(config)

		let text = switch (mechanism, only) {
		case (nil, _): String(localized: .IRC.saslMechanismSetAutomatic)
		case let (mechanism?, false): String(localized: .IRC.saslMechanismSet(mechanism.wireName))
		case let (mechanism?, true): String(localized: .IRC.saslMechanismSetOnly(mechanism.wireName))
		}
		host.printDebugInformation(toConsole: text)
	}

	/// The account, what the server offers, the preference, and what each
	/// mechanism would do on this connection, one line each.
	private func statusLines(on host: any SASLHost) -> [String] {
		var lines: [String] = []

		if let account = host.signedInAccount {
			lines.append(String(localized: .IRC.saslStatusAccount(account)))
		} else {
			lines.append(String(localized: .IRC.saslStatusNotSignedIn))
		}
		if let mechanism = lastAuthenticatedMechanism {
			lines.append(String(localized: .IRC.saslStatusLastMechanism(mechanism.wireName)))
		}

		if let offered = host.offeredSASLMechanisms {
			let names = offered.isEmpty ? String(localized: .IRC.saslStatusOfferedUnlisted) : offered.joined(separator: ", ")
			lines.append(String(localized: .IRC.saslStatusOffered(names)))
		} else {
			lines.append(String(localized: .IRC.saslStatusNotOffered))
		}

		lines.append(Self.preferenceStatusLine(for: host.config))

		for mechanism in SASLMechanism.defaultOrder {
			let availability = host.saslAvailability(of: mechanism)
			lines.append(String(localized: .IRC.saslStatusMechanismLine(
				mechanism.wireName,
				SASLAvailabilityText.describe(availability)
			)))
		}

		return lines
	}

	private static func preferenceStatusLine(for config: ServerConfig) -> String {
		guard let preference = config.saslMechanismPreference else {
			return String(localized: .IRC.saslStatusPreferenceAutomatic)
		}
		return config.saslUsesOnlyPreferredMechanism
			? String(localized: .IRC.saslStatusPreferenceOnly(preference.wireName))
			: String(localized: .IRC.saslStatusPreference(preference.wireName))
	}
}

/// How the console names a mechanism's availability.
enum SASLAvailabilityText {
	static func describe(_ availability: SASLAvailability) -> String {
		switch availability {
		case .usable: String(localized: .IRC.saslAvailabilityUsable)
		case .needsConsent: String(localized: .IRC.saslAvailabilityNeedsConsent)
		case let .unavailable(reason): describe(reason)
		}
	}

	static func describe(_ reason: SASLUnavailableReason) -> String {
		switch reason {
		case .noClientCertificate: String(localized: .IRC.saslUnavailableNoClientCertificate)
		case .externalDisabled: String(localized: .IRC.saslUnavailableExternalDisabled)
		case .noSigningKey: String(localized: .IRC.saslUnavailableNoSigningKey)
		case .noPassword: String(localized: .IRC.saslUnavailableNoPassword)
		case .noBearerToken: String(localized: .IRC.saslUnavailableNoBearerToken)
		case .requiresTLS: String(localized: .IRC.saslUnavailableRequiresTls)
		case .clearTextNotPermitted: String(localized: .IRC.saslUnavailableClearTextNotPermitted)
		case .accountCredentialsWithheld: String(localized: .IRC.saslUnavailableCredentialsWithheld)
		}
	}
}
