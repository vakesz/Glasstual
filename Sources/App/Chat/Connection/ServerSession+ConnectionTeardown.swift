// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension SessionDisconnectMode {
	/// The mode a disconnect is reported under: a rejected certificate says so
	/// whatever the session had configured for this disconnect.
	static func effective(
		configured: SessionDisconnectMode,
		errorDomain: String?,
		errorCode: Int?
	) -> SessionDisconnectMode {
		guard errorDomain == connectionErrorDomain,
		      errorCode == Int(ConnectionErrorCode.badCertificate.rawValue)
		else { return configured }
		return .badCertificate
	}
}

extension ServerSession {
	func stopAllTimers() {
		stopAutojoinTimer()
		stopAutojoinDelayedWarningTimer()
		cancelPendingAutojoin()
		presence.cancelScheduledWork()
		stopReconnectTimer()
		stopRetryTimer()
		stopPongTimer()
		sasl.cancelScheduledWork()
		readMarkers.cancelScheduledWork()
	}

	func resetAllPropertyValues() {
		if let policy = sts.resetForTeardown() {
			_ = environment.services.stsPolicies.applyCapabilityValues(
				policy.values, forHost: policy.host, connectedPort: policy.port,
				transport: policy.transport, secured: true, certificateChainValidated: true
			)
		}
		batchMessages.dequeueEntries()
		typingTracker.removeAll()
		typingSender.removeAll()

		replies = PendingReplies()
		reconnect.connectDelay = 0
		presence.connectionDidReset()
		cancelConnectCommandSettling()
		autojoin.delayedWarningCount = 0
		connectionState.clearTransport()
		isLoggedIn = false
		connectionState.clearShutdown()
		whoisReply = nil
		registration = ConnectionRegistration()
		unprintedEchoes.removeAll()
		away.resetForTeardown()
		znc = ZNCSession()
		directConnections.connectionDidReset()
		prompts?.withdrawPrompts(inSession: uniqueIdentifier, connectionBoundOnly: true)
		for collaborator in [xdcc, chatHistory, readMarkers] as [any ConnectionScoped] {
			collaborator.connectionDidReset()
		}
		// Reconnect intent belongs to the pending schedule, which survives this reset.
		liveness.resetForTeardown()
		endpoints.current = nil
		sessionCredentials.deleteRetired()
		identity = SessionIdentity()

		for collaborator in [sasl, accountRequirement, accountRegistration, metadata, callerID] as [any ConnectionScoped] {
			collaborator.connectionDidReset()
		}
		resetCapabilityNegotiation()
		removeAllUsers()
	}

	func changeStateOff(withError disconnectError: Error? = nil) {
		guard isConnecting || isConnected else { return }

		let terminating = isTerminating
		socket = nil
		removeTimedCommands()
		presence.requests.removeCommands()
		stopAutojoinTimer()
		cancelPendingAutojoin()
		stopAutojoinDelayedWarningTimer()
		presence.cancelScheduledWork()
		stopPongTimer()
		stopRetryTimer()
		cancelDelayedDisconnect()
		cancelPendingSessionTasks()

		reconnect.clearBackoffIfRegistrationHeld(until: ProcessInfo.processInfo.systemUptime)
		if !terminating, reconnect.isEnabled {
			startReconnectTimer()
			reconnect.isEnabled = reconnect.timer.isActive
		} else {
			reconnect.isEnabled = false
		}
		if !reconnect.isEnabled {
			/* Nothing is scheduled, so the backoff has nothing to grow for. A
			 user-initiated disconnect ends the run, and the connection the user
			 starts next must not inherit the delay this one had reached. */
			reconnect.attemptCount = 0
		}

		apply(supportInfo.reset())
		clearAddressBookCache()
		presence.forgetTrackedUsers()

		if !terminating {
			presentDisconnect(disconnectError)
		}

		endLoggingSessions()
		resetAllPropertyValues()

		if !terminating, let output {
			output.sidebarNeedsRefresh()
			output.updateTitle(for: self)
		}
	}
}

private extension ServerSession {
	func presentDisconnect(_ disconnectError: Error?) {
		let nsError = disconnectError as NSError?
		let disconnectMode = SessionDisconnectMode.effective(
			configured: disconnectType,
			errorDomain: nsError?.domain,
			errorCode: nsError?.code
		)

		if let disconnectError {
			printError(disconnectError.localizedDescription, asCommand: ChatLineFormat.defaultCommand)
		}

		let disconnectMessage = disconnectMode.reasonText
		for conversation in conversationList {
			guard conversation.isActive else {
				conversation.errorOnLastJoinAttempt = false
				continue
			}
			conversation.deactivate()
			if !conversation.isConsole {
				printDebugInformation(disconnectMessage, in: conversation)
			}
		}

		printDebugInformation(toConsole: disconnectMessage)
		presentation?.mark()

		/* Only a connection that dropped is news: a quit or a disconnect the
		 person asked for, and the hop to another server, are what they just did. */
		if !isQuitting, !isDisconnecting, disconnectMode != .serverRedirect {
			environment.services.notifications?.announce(
				String(localized: .ChatNotifications.announcementDisconnected(networkNameAlt))
			)
		}
	}
}
