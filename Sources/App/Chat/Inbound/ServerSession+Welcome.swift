// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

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
		reconnect.isEnabledForSleepMode = false
		registration.nicknameRetry.sentNickname = nil
		userNickname = nickname
		successfulConnects += 1
		socket?.enforceFloodControl()

		resendAwayAfterRegistration()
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
		presence.didReceiveWelcome()
		output?.sidebarNeedsRefresh()
		output?.updateTitle(for: self)
		flushPreRegistrationISupportEffects()

		accountRequirement.didReceiveWelcome()
		accountRegistration.didReceiveWelcome()
		metadata.didReceiveWelcome()
		performAutoJoin()
		chatHistory.scheduleTargetsSweep()
		presence.scheduleTracking()
	}
}
