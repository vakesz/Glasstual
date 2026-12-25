// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

// MARK: - Connect commands

extension ServerSession {
	/// Whether one of the connect commands identifies to services.
	private var connectCommandsIdentify: Bool {
		config.loginCommands.contains(where: StartupCommandPolicy.identifiesNickServ)
	}

	/// Whether the automatic join waits for services to confirm the account.
	private var joinRequiresAuthentication: Bool {
		config.autojoinWaitsForNickServ || connectCommandsIdentify
	}

	func beginConnectCommands() {
		guard startup.commands == .pending else { return }
		startup.requiresAuthentication = joinRequiresAuthentication
		if isCapabilityEnabled(.isIdentifiedWithSASL) {
			startup.authentication = .confirmed
		}
		startup.commands = .dispatching
		if connectCommandsIdentify, startup.authentication != .confirmed {
			noteIdentificationSent()
		}
		for command in config.loginCommands {
			sendCommand(command, completeTarget: false, target: nil)
		}
		markConnectCommandsPerformed()
	}

	/// Complete dispatch before evaluating any automatic join, even when the
	/// fixed-delay setting is off.
	func markConnectCommandsPerformed() {
		guard startup.commands == .pending || startup.commands == .dispatching else { return }
		startup.requiresAuthentication = joinRequiresAuthentication
		startup.commands = .settling
		let delay = AutojoinPolicy.delayAfterConnectCommands(
			waitsForConnectCommands: config.autojoinWaitsForConnectCommands && !connectCommandsIdentify,
			hasConnectCommands: !config.loginCommands.isEmpty,
			configuredDelay: config.autojoinDelayAfterConnectCommands
		)
		guard delay > 0 else { settleConnectCommands(); return }
		let identifier = startup.identifier
		startup.settlingTask = Task { [weak self] in
			guard let clock = self?.startupClock else { return }
			await clock.wait(delay)
			guard !Task.isCancelled, let self, startup.identifier == identifier else { return }
			settleConnectCommands()
		}
	}

	func settleConnectCommands() {
		guard startup.commands == .settling else { return }
		startup.settlingTask = nil
		startup.commands = .ready
		performAutoJoin()
	}

	func cancelConnectCommandSettling() {
		stopAutojoinTimer()
		autojoin.pendingChannels = nil
		startup.cancel()
		startup = StartupState()
	}
}

// MARK: - Identification

extension ServerSession {
	/// An identification is on its way to services. One sent after the wait ran
	/// out does not hold the automatic join back again.
	func noteIdentificationSent() {
		startup.authentication = startup.authentication.isTimedOut
			? .timedOut(identificationSent: true)
			: .waiting(identificationSent: true)
	}

	func noteAccountAuthenticated() {
		guard !isTerminating, !isQuitting, !isDisconnecting else { return }
		if startup.authentication != .confirmed {
			socket?.config.diagnostics?.record(.authenticated)
		}
		startup.authentication = .confirmed
		startup.authenticationTimer?.stop()
		startup.authenticationTimer = nil
		if startup.requiresAuthentication {
			performAutoJoin()
		}
	}

	/** Called after the connection host completes the identification write.

	 The automatic join can already have started the long unattended wait,
	 because 001 usually lands before the IDENTIFY line has gone out. The
	 write is the better signal: services answer it within seconds, so its
	 short deadline replaces whatever was armed before it. */
	func noteNickServIdentificationWritten() {
		guard !isTerminating, !isQuitting, !isDisconnecting,
		      startup.requiresAuthentication, startup.authentication.isUnresolved
		else { return }
		startup.authentication = .waiting(identificationSent: true)
		startAuthenticationTimer(after: 30)
	}

	/** Starts the clock on a wait for an identification that nothing has
	 reported as written, and tells the user it is waiting.

	 Called where the wait actually begins: the automatic join that finds the
	 startup state unwilling to join yet. Nothing else knows that the
	 identification may never arrive on its own. */
	func beginUnattendedAuthenticationWait() {
		guard !isTerminating, !isQuitting, !isDisconnecting,
		      startup.requiresAuthentication, startup.authentication.isUnresolved
		else { return }

		/* `performAutoJoin` stops the warnings on its way in, because most of
		 its callers are about to join. This one is not, so they go back on
		 every time the wait is re-entered. */
		startAutojoinDelayedWarningTimer()

		/* The timer says whether the wait has a deadline. A connect command
		 that identifies has the session waiting before its line is written, and
		 a write that is never reported must still end the wait. */
		guard startup.authenticationTimer == nil else { return }

		if startup.authentication == .pending {
			startup.authentication = .waiting(identificationSent: false)
		}
		startAuthenticationTimer(after: AutojoinPolicy.unattendedAuthenticationDeadline)
	}

	private func startAuthenticationTimer(after deadline: TimeInterval) {
		startup.authenticationTimer?.stop()
		let identifier = startup.identifier
		startup.authenticationTimer = SessionTimer.once(after: deadline) { [weak self] in
			self?.authenticationDeadlineExpired(for: identifier)
		}
	}

	func authenticationDeadlineExpired(for identifier: UUID) {
		guard startup.identifier == identifier, case .waiting = startup.authentication,
		      isLoggedIn, !isTerminating, !isQuitting, !isDisconnecting else { return }
		startup.authenticationTimer?.stop()
		startup.authenticationTimer = nil
		startup.authentication = .timedOut(identificationSent: false)
		printDebugInformation(toConsole: String(localized: .IRC.nickServIdentificationTimedOut))
		performAutoJoin()
	}
}
