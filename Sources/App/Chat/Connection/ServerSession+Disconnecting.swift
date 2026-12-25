// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerSession {
	func disconnect() {
		if isConnecting, socket == nil {
			// Credential preparation is already a connection attempt, but has no
			// socket delegate to deliver its completion to removal/reconnect callers.
			connectionState.beginDisconnect()
			output?.updateTitle(for: self)
			ServerSessionWillDisconnect(subject: self).post()
			changeStateOff()
			invokeDisconnectCallbacks()
			ServerSessionDidDisconnect(subject: self).post()
			return
		}
		cancelPendingSessionTasks()
		cancelDelayedDisconnect()
		guard isConnecting || isConnected, let socket else { return }
		connectionState.beginDisconnect()
		output?.updateTitle(for: self)
		ServerSessionWillDisconnect(subject: self).post()
		socket.close()
	}

	func quit() {
		let comment = disconnectType == .computerSleep
			? config.sleepModeLeavingComment
			: config.normalLeavingComment
		quit(withComment: comment)
	}

	func quit(withComment comment: String) {
		guard isConnecting || isConnected, isQuitting == false, isDisconnecting == false else { return }
		connectionState.beginQuit()
		if isConnecting, socket == nil {
			cancelReconnect()
			ServerSessionWillSendQuit(subject: self).post()
			disconnect()
			return
		}
		cancelPendingSessionTasks()
		socket?.beginCloseDeadline()
		cancelReconnect()
		ServerSessionWillSendQuit(subject: self).post()
		socket?.clearSendQueue()
		guard isLoggedIn else {
			disconnect()
			return
		}
		send(.quit, arguments: [comment])

		/* Held so that a reconnect inside the two-second window cannot have this
		 stale block tear down the *new* session. */
		scheduled.delayedDisconnect = SessionTimer.once(after: 2) { [weak self, weak socket] in
			guard let self, self.socket === socket else { return }

			scheduled.delayedDisconnect = nil
			disconnect()
		}
	}

	func cancelDelayedDisconnect() {
		scheduled.delayedDisconnect?.stop()
		scheduled.delayedDisconnect = nil
	}

	func cancelPendingSessionTasks() {
		outboundTextProducer?.cancel()
		if startup.credentialTask != nil, socket == nil {
			connectionState.cancelPreparation()
			output?.updateTitle(for: self)
		}
		scheduled.cancelPending()
		readMarkers.timer.stop()
		readMarkers.pendingConversations.removeAll()
		resetSASLNegotiation()
		sessionCredentials.forget()
		cancelConnectCommandSettling()
		presencePolling.cancelPopulation()
		typingSender.removeAll()
	}

	func cancelReconnect() {
		cancelScheduledConnection()
		reconnect.isEnabled = false
		reconnect.isEnabledForSleepMode = false
		endpoints.dropPendingRedirect()
		stopReconnectTimer()
		output?.updateTitle(for: self)
	}
}

// MARK: - Reachability

extension ServerSession {
	func noteReachabilityChanged(_ reachable: Bool) {
		guard reachable == false else { return }
		disconnectOnReachabilityChange()
	}

	/** Tears the session down when the network the user was on has gone.

	 Only a logged-in session is worth disconnecting, and only when the user
	 asked for it: a session still registering has nothing to quit, and one that
	 stays connected across a network change is the default. */
	func disconnectOnReachabilityChange() {
		guard isLoggedIn, config.performDisconnectOnReachabilityChange else { return }

		disconnectType = .reachabilityChange
		reconnect.isEnabled = true
		disconnect()
	}
}
