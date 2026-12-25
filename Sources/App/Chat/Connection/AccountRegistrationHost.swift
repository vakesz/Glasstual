// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What the connection does with a new account's password.
enum RegistrationCredentialRoute {
	case allowed
	/// Nobody checked the certificate, so the user decides.
	case needsConsent
	case refused(AccountRegistrationFailure)
}

/// What ``AccountRegistrar`` needs of the session besides ``SessionContext``.
protocol AccountRegistrationHost: SessionContext {
	var connectionState: SessionConnectionState { get }
	/// The server's rules, from what the current offer says.
	var offeredAccountRegistration: AccountRegistrationCapabilityValues { get }
	/// Whether the session is one network of a bouncer.
	var isBouncerNetwork: Bool { get }
	/// Whether this connection is signed in to an account.
	var isAuthenticatedToAccount: Bool { get }

	/// Whether `CAP END` went out.
	var hasEndedCapabilityNegotiation: Bool { get }
	/// Whether `CAP END` is held back for a registration.
	var holdsNegotiationForRegistration: Bool { get }
	func pauseCapabilityNegotiation(_ reason: CapabilityNegotiationHolds)
	func resumeCapabilityNegotiation(_ reason: CapabilityNegotiationHolds)

	/// Connects the way the Connect command does.
	func connectToRegister()
	/// Whether the password may go out on the connection as it stands.
	var registrationCredentialRoute: RegistrationCredentialRoute { get }
	/// Asks whether the password may go to a server whose certificate was not
	/// checked. Neither closure runs once the connection it was about is gone.
	func askToSendRegistrationCredentials(
		sent: @escaping @MainActor () -> Void,
		declined: @escaping @MainActor () -> Void
	)
	/// Asks for the password of the new account `name` in a secure field.
	/// `register` hears a password that was typed, and nothing otherwise.
	func askForRegistrationPassword(account name: String, register: @escaping @MainActor (String) -> Void)

	/// Prints a reply no registration consumed, unless a message rule hides it.
	func printUnclaimedReply(_ message: Message)
	/// The connection is signed in to `account`, as if by SASL.
	func noteAccountRegistered(_ account: String)
	/// Saves the new password for SASL and signs in with it from now on.
	/// `completion` hears whether the keychain took it.
	func saveRegisteredCredentials(account: String, password: String, completion: @escaping @MainActor (Bool) -> Void)
}

extension AccountRegistrationHost {
	var isConnectedOrConnecting: Bool {
		connectionState.isConnected || connectionState.isConnecting
	}
}
