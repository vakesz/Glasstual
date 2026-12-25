// Copyright (c) 2011 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os
import Security

private let zncLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "ZNCSession"
)

/// What ZNC adds on top of plain IRC: the `/attach`, `/detach` and `/znccert`
/// commands.
extension ServerSession {
	func dispatchZNCCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		guard znc.isConnected else {
			printDebugInformation(String(localized: .Bouncer.zncConnectionRequired))
			return
		}

		switch command {
		case .znccert:
			presentZNCCertificateChain()
		case .attach, .detach:
			updateZNCAttachment(
				isAttaching: command == .attach,
				channelName: parsed.arguments.rest,
				targetConversation: targetConversation
			)
		default:
			break
		}
	}

	private func updateZNCAttachment(isAttaching: Bool, channelName: String, targetConversation: Conversation?) {
		let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
		let target = stringIsChannelName(name) ? findConversation(name) : targetConversation
		guard let target else { return }

		target.autoJoin = isAttaching
		updateStoredConversationList()
		chatSession?.savePeriodically()
		if isAttaching {
			joinUnlistedChannel(target.name)
		} else {
			sendLine("DETACH \(target.name)")
			printDebugInformation(String(localized: .Bouncer.detachConfirmation(target.name)), in: target)
		}
	}

	/** Shows the certificate chain ZNC reported, in the system's trust sheet.

	 ZNC sends the chain as a PEM sequence in a `znc.in/cert` batch, so it is
	 imported before a `SecTrust` can be made of it. */
	private func presentZNCCertificateChain() {
		guard let certificateData = zncCertificateChainData else {
			printDebugInformation(String(localized: .Bouncer.noInformationAvailable))
			return
		}

		guard let certificates = Self.certificates(fromPEMSequence: certificateData),
		      let trust = Self.basicTrust(for: certificates)
		else {
			printDebugInformation(String(localized: .Bouncer.certificateConversionError))
			return
		}

		environment.services.certificates?.presentChain(
			trust,
			title: networkName ?? serverAddress ?? "",
			closeButton: String(localized: .Bouncer.closeButton)
		)
	}

	static func certificates(fromPEMSequence data: Data) -> [SecCertificate]? {
		var parameters = SecItemImportExportKeyParameters()
		parameters.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
		parameters.flags = []
		var format = SecExternalFormat.formatPEMSequence
		var type = SecExternalItemType.itemTypeCertificate
		var importedItems: CFArray?
		let status = SecItemImport(
			data as CFData,
			nil,
			&format,
			&type,
			[],
			&parameters,
			nil,
			&importedItems
		)

		guard status == errSecSuccess, let certificates = importedItems as? [SecCertificate],
		      certificates.isEmpty == false
		else { return nil }
		return certificates
	}

	/// A basic X.509 trust over the chain. The bouncer's certificate is not the
	/// one this connection was made with, so there is no host name to check it
	/// against; the panel is showing the chain, not judging it.
	private static func basicTrust(for certificates: [SecCertificate]) -> SecTrust? {
		var trust: SecTrust?
		guard SecTrustCreateWithCertificates(
			certificates as CFArray,
			SecPolicyCreateBasicX509(),
			&trust
		) == errSecSuccess else { return nil }
		return trust
	}
}

// MARK: - Modules and notifications

extension ServerSession {
	func detectZNC(from message: Message) {
		guard znc.isConnected == false, message.sender.isServer, message.senderNickname == ServerQuirks.ZNC.serverName else { return }

		znc.isConnected = true
		zncLogger.info("ZNC detected")
	}

	func nicknameIsZNCUser(_ nickname: String) -> Bool {
		znc.isConnected && nickname.hasPrefix(ServerQuirks.ZNC.modulePrefix)
	}

	/// Folded the way the server folds nicknames, so `*Status` and `*status`
	/// name the same module.
	func nickname(_ nickname: String, isZNCUser zncNickname: String) -> Bool {
		guard let moduleNickname = nicknameAsZNCUser(zncNickname) else { return false }
		return casefoldNickname(nickname) == casefoldNickname(moduleNickname)
	}

	func nicknameAsZNCUser(_ nickname: String) -> String? {
		guard znc.isConnected else { return nil }
		return ServerQuirks.ZNC.nickname(forModuleNamed: nickname)
	}

	func sendCommand(_ command: String, toZNCModuleNamed module: String) {
		guard let destination = nicknameAsZNCUser(module) else { return }
		sendLine("ZNC \(destination) \(command)")
	}

	/** Whether `message` may raise a notification.

	 Chat history the session asked for never does. Past that the question is
	 only what a bouncer replays: a playback batch is recognised by its type
	 where the server negotiated `batch`, and by the replay flag where it did
	 not. */
	func isSafeToPostNotification(for message: Message, in conversation: Conversation?) -> Bool {
		guard batchMessage(ofKind: .chatHistory, containing: message) == nil else {
			return false
		}

		guard znc.isConnected else { return true }

		if config.zncIgnoreUserNotifications, conversation.map({ nicknameIsZNCUser($0.name) }) == true {
			return false
		}

		guard config.zncIgnorePlaybackNotifications else { return true }

		if isCapabilityEnabled(.batch) {
			return message.parentBatchMessage?.kind != .zncPlayback
		}

		return message.isReplayed == false
	}
}

// MARK: - Playback

extension ServerSession {
	func clearZNCPlayback(for conversation: Conversation) {
		guard znc.isConnected else { return }
		clearPlayback(for: conversation)
	}

	func clearPlayback(for conversation: Conversation) {
		guard isCapabilityEnabled(.playback), conversation.isDirect, conversation.isDirectForZNCUser == false else { return }

		sendPlaybackCommand("clear \(conversation.name)")
	}

	func requestPlayback() {
		guard isCapabilityEnabled(.playback) else { return }

		/* chathistory is requested per target as channels are joined and only
		 fetches what the local scrollback lacks. It wins over a bouncer replaying
		 everything. */
		guard isCapabilityEnabled(.chatHistory) == false else { return }

		sendPlaybackCommand(zncPlaybackCommand(
			successfulConnects: successfulConnects,
			onlyLatestOnFirstConnect: config.zncOnlyPlaybackLatest,
			lastMessageServerTime: lastMessageServerTime
		))
	}

	/// The module takes commands addressed to it once the bouncer is known to be
	/// a ZNC; before that the only way to reach it is as an ordinary direct
	/// conversation.
	private func sendPlaybackCommand(_ command: String) {
		if znc.isConnected {
			sendCommand(command, toZNCModuleNamed: ServerQuirks.ZNC.playbackModule)
		} else {
			send(.privmsg, arguments: ["*playback", command])
		}
	}
}

/** The ZNC playback request for this connect.

 A reconnect asks for everything since the last line the session saw; a first
 connect asks for everything, unless the user only wants the latest. The
 module reads fractional timestamps, so the milliseconds are kept: a whole
 second would skip or repeat the lines around it. */
func zncPlaybackCommand(
	successfulConnects: UInt,
	onlyLatestOnFirstConnect: Bool,
	lastMessageServerTime: TimeInterval
) -> String {
	let shouldUseTimestamp = (
		successfulConnects > 1 || (successfulConnects == 1 && onlyLatestOnFirstConnect)
	) && lastMessageServerTime > 0

	guard shouldUseTimestamp else { return "play * 0" }
	return String(format: "play * %.3f", lastMessageServerTime)
}
