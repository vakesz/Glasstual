// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

enum NicknameRetryPolicy {
	static let fallbackNickname = "0"

	/** How many nicknames the session tries before it stops asking.

	 Ten is a full alternate list and several rounds of padding behind it, which
	 is more than a server refusing one name in use needs. What it stops is the
	 server that refuses every name — a `NICKLEN` the session cannot satisfy, a
	 ban on the whole family of names, or services holding them — where each
	 432/433 produced another NICK and the exchange only ended when one side gave
	 up on the connection. */
	static let maximumAttempts: UInt = 10

	static func alternate(at attempt: UInt, from nicknames: [String]) -> String? {
		guard attempt < nicknames.count else { return nil }
		return nicknames[Int(attempt)]
	}

	static func padded(_ nickname: String?, maximumLength: UInt) -> String {
		guard let nickname,
		      let padded = nickname.padNickname(
		      	withCharacter: 95,
		      	maximumLength: maximumLength
		      )
		else { return fallbackNickname }
		return padded
	}
}

extension ServerSession {
	func resetCapabilityNegotiation() {
		capabilityNegotiation.reset()
		sasl.mechanism = nil
		sasl.offeredMechanisms = nil
		sasl.scramSession = nil
		sasl.incomingPayload = nil
		sasl.triedMechanisms.removeAll()
		sasl.lastAuthenticatedMechanism = nil
		sasl.phase = .registration
		sasl.pendingReauthentication = nil
		sasl.status = .idle
		failPendingDeliveriesForDisconnect()
		SessionCapabilitiesDidChange(subject: self).post()
	}

	func receivePing(_ message: Message) {
		guard !message.params.isEmpty else { return }
		sendPong(message.sequence(0))
		_ = shouldPrintReceivedMessage(message)
	}

	func receiveAwayNotifyCapability(_ message: Message) {
		guard isCapabilityEnabled(.awayNotify), let nickname = message.senderNickname else { return }
		let isAway = !message.sequence.isEmpty
		modifyUser(withNickname: nickname, asAway: isAway)
		recordMonitoredActivity(of: nickname, away: isAway)
	}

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

		accountRegistrationDidReceiveWelcome()
		metadataDidReceiveWelcome()
		performAutoJoin()
		scheduleChatHistoryTargetsSweep()

		presencePolling.populationTask?.stop()
		presencePolling.populationTask = SessionTimer.once(after: 10) { [weak self] in
			self?.populateISONTrackedUsersList()
		}
	}

	func receiveNicknameCollisionError(_: Message) {
		guard isConnected, !isLoggedIn else { return }
		printDebugInformation(
			toConsole: String(localized: .IRC.cannotUseNicknameTryingAnother(registration.nicknameRetry.sentNickname ?? ""))
		)

		/* Past the ceiling the session says so once and waits: the count is reset
		 when the user's own /nick lands, so asking again is what starts it over. */
		guard registration.nicknameRetry.attempt < NicknameRetryPolicy.maximumAttempts else {
			if registration.nicknameRetry.attempt == NicknameRetryPolicy.maximumAttempts {
				registration.nicknameRetry.attempt += 1
				printDebugInformation(toConsole: String(localized: .IRC.nicknameRetriesExhausted))
			}

			return
		}

		if let nickname = NicknameRetryPolicy.alternate(
			at: registration.nicknameRetry.attempt,
			from: config.alternateNicknames
		) {
			registration.nicknameRetry.sentNickname = nickname
			changeNickname(nickname)
		} else {
			tryAnotherNickname()
		}
		registration.nicknameRetry.attempt += 1
	}

	/** The length to pad a retried nickname to.

	 A hardcoded 31 used to stand here, so on a network advertising a shorter
	 `NICKLEN` the server answered 432 again and the retry ran over the wire
	 until `padNickname` had nothing left to pad. */
	private var nicknameRetryMaximumLength: UInt {
		guard supportInfo.configurationReceived, supportInfo.maximumNicknameLength > 0 else {
			return UInt(ProtocolLimits.defaultNicknameMaximumLength)
		}

		return supportInfo.maximumNicknameLength
	}

	func tryAnotherNickname() {
		guard isConnected, !isLoggedIn else { return }
		let nickname = NicknameRetryPolicy.padded(
			registration.nicknameRetry.sentNickname,
			maximumLength: nicknameRetryMaximumLength
		)
		registration.nicknameRetry.sentNickname = nickname
		changeNickname(nickname)
	}
}

extension ServerSession {
	/// Sends the registration lines, or asks first when the server password
	/// cannot go out on this connection as it stands.
	func beginRegistration() {
		guard let password = sessionServerPassword, password.isEmpty == false else {
			sendRegistration(password: nil)
			return
		}
		if permitsCredentialsInClear {
			sendRegistration(password: password)
			return
		}
		guard mayAskToSendCredentials else {
			reportWithheldCredentials()
			sendRegistration(password: nil)
			return
		}

		/* One question for every credential this connection would carry: the
		 answer is recorded for the host and port, and SASL `PLAIN` reads it. */
		registration.gate = .awaitingCredentialConsent
		sessionCredentials.reportedWithheldCredentials = true
		askToSendCredentials(
			sent: { session in
				guard session.registration.gate == .awaitingCredentialConsent else { return }
				session.sendRegistration(password: session.sessionServerPassword)
			},
			declined: { session in
				guard session.registration.gate == .awaitingCredentialConsent else { return }
				session.printDebugInformation(toConsole: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
				session.sendRegistration(password: nil)
			}
		)
	}

	private func sendRegistration(password: String?) {
		registration.gate = .sent

		/* What `USER` sends: an empty username or real name falls back to the
		 nickname, and the mode bits are the RFC 2812 ones for invisible and
		 plain. */
		let username = config.username.isEmpty ? config.nickname : config.username
		let realName = config.realName.isEmpty ? config.nickname : config.realName
		let modeSymbols = config.setInvisibleModeOnConnect ? "8" : "0"
		sendCapability("LS", data: "302")
		if let password {
			sendPassword(password)
		}
		changeNickname(config.nickname)
		send(.user, arguments: [username, modeSymbols, "*", realName])
	}
}

private let sessionTextEncodingLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "TextEncoding"
)

extension ServerSession {
	private var textEncodingOptions: TextEncodingOptions {
		/* The configuration persists the encodings as their raw values, which
		 is what the on-disk format has always held; they become the type here
		 and stay typed from here on. */
		TextEncodingOptions(
			primary: String.Encoding(rawValue: config.primaryEncoding),
			fallback: String.Encoding(rawValue: config.fallbackEncoding),
			requiresUTF8: supportInfo.utf8Only || socket?.webSocketFraming?.requiresUTF8 == true
		)
	}

	var effectivePrimaryEncoding: String.Encoding {
		textEncodingOptions.primary
	}

	var effectiveFallbackEncoding: String.Encoding {
		textEncodingOptions.fallback
	}

	func encodeIRCLine(_ line: String) -> Data? {
		textEncodingOptions.encodeIRCLine(line)
	}

	func decodeIRCLine(_ data: Data) -> String? {
		textEncodingOptions.decodeIRCLine(data)
	}

	func convert(toCommonEncoding string: String) -> Data? {
		let data = textEncodingOptions.encode(string)
		if data == nil {
			sessionTextEncodingLogger.error("NSData encode failure")
		}
		return data
	}

	func convert(fromCommonEncoding data: Data) -> String? {
		let string = textEncodingOptions.decode(data)
		if string == nil {
			sessionTextEncodingLogger.error("NSData decode failure")
		}
		return string
	}
}
