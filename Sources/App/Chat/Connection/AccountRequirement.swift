// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What ``AccountRequirement`` needs of the session besides ``SessionContext``.
protocol AccountRequirementHost: SessionContext {
	/// Whether the session is one network of a bouncer, whose account is the
	/// bouncer's to set up.
	var isBouncerNetwork: Bool { get }
	/// Whether this connection is signed in to an account.
	var isAuthenticatedToAccount: Bool { get }
	/// Whether an account is being created on this connection, which hears of
	/// the refusal itself.
	var isRegisteringAccount: Bool { get }
	/// Whether the server lets an account be created before its welcome.
	var offersRegistrationBeforeWelcome: Bool { get }

	/// Stops connecting by itself once this connection has closed, and then
	/// runs `closed` if the session stays disconnected.
	func stopReconnecting(closed: @escaping @MainActor () -> Void)
	/// Asks how to get an account for the next connection.
	func askForAccount(offersRegistration: Bool)
}

/** A server that lets nobody in without an account.

 The refusal is noted when it arrives and acted on when the connection ends:
 connecting again would be refused the same way, so nothing reconnects by
 itself, and the reader is asked once how to get an account. */
final class AccountRequirement: ConnectionScoped {
	private struct Refusal {
		let asks: Bool
		let offersRegistration: Bool
	}

	private(set) weak var host: (any AccountRequirementHost)?
	private var refusal: Refusal?

	init(host: any AccountRequirementHost) {
		self.host = host
	}

	/// `FAIL * ACCOUNT_REQUIRED`. Read before a running registration hears it.
	func receiveFailure(_ message: Message) {
		guard message.remoteCommand == .fail, message.params.count >= 2,
		      message.params[1] == AccountRegistrationReplyCode.accountRequired.rawValue
		else { return }
		noteRefusal()
	}

	/// `ERROR`, the server's last word on a connection. One it refuses before the
	/// welcome is about the account when the server said it requires one.
	func receiveError() {
		guard let host, host.supportInfo.requiresAccount, host.isAuthenticatedToAccount == false else { return }
		noteRefusal()
	}

	func didReceiveWelcome() {
		refusal = nil
	}

	func connectionDidReset() {
		guard let host, let refusal else { return }
		self.refusal = nil
		host.stopReconnecting { [weak host] in
			guard refusal.asks else { return }
			host?.askForAccount(offersRegistration: refusal.offersRegistration)
		}
	}

	func cancelScheduledWork() {}

	private func noteRefusal() {
		guard let host, refusal == nil, host.isLoggedIn == false else { return }
		refusal = Refusal(
			asks: host.isBouncerNetwork == false && host.isRegisteringAccount == false,
			offersRegistration: host.offersRegistrationBeforeWelcome
		)
	}
}
