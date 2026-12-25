// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerSession {
	/// `RPL_WELCOME`: registration is complete and the session is logged in.
	func receiveInit(_ message: Message) {
		guard !isLoggedIn, !isTerminating, !isQuitting, !isDisconnecting,
		      let nickname = message.params.first else { return }
		startPongTimer()
		stopRetryTimer()
		isLoggedIn = true
		socket?.config.diagnostics?.record(.registered)
		supportInfo.serverAddress = message.senderHostmask
		presencePolling.isFirstISONReply = true
		reconnect.isEnabledForSleepMode = false
		registration.nicknameRetry.sentNickname = nil
		userNickname = nickname
		successfulConnects += 1
		socket?.enforceFloodControl()

		beginConnectCommands()

		if isCapabilityEnabled(.zncCertInfoModule) {
			sendCommand(
				ServerQuirks.ZNC.sendCertificateChainCommand,
				toZNCModuleNamed: ServerQuirks.ZNC.certificateInfoModule
			)
		}
		requestPlayback()
		requestBouncerNetworks()

		let output = output
		/* Presumed present until a MONITOR reply or the ISON poll says otherwise;
		 activating now is what asks the server for each direct conversation's
		 history. */
		for directConversation in conversationList where directConversation.isDirect {
			applyPresence(true, to: directConversation)
		}
		output?.sidebarNeedsRefresh()
		output?.updateTitle(for: self)
		flushPreRegistrationISupportEffects()

		accountRegistration.didReceiveWelcome()
		metadata.didReceiveWelcome()
		performAutoJoin()
		chatHistory.scheduleTargetsSweep()

		presencePolling.populationTask?.stop()
		presencePolling.populationTask = SessionTimer.once(after: 10) { [weak self] in
			self?.populateISONTrackedUsersList()
		}
	}
}
