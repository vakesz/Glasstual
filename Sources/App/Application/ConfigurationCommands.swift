// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** `/serverconfig`, `/channelconfig` and `/setcolor` with a colour.

 Each edit is made on a fresh copy of the editor's model, validated by the
 model exactly as the sheet validates, and saved by the ``ConfigurationEditor``
 the sheet saves through. A
 secret is never read from the command line: naming a secret setting alone asks
 for it in a secure field, as an alert or in the conversation. */
@MainActor
final class ConfigurationCommands: ConfigurationCommanding {
	/// Reads secrets from the keychain, off the main actor.
	var readSecrets: KeychainSecretLoader.Read = { await KeychainSecretLoader.read($0) }

	private let editor: ConfigurationEditor

	init(editor: ConfigurationEditor) {
		self.editor = editor
	}

	// MARK: - Server

	func performServerConfiguration(_ arguments: String, on session: ServerSession) -> [String] {
		let (name, value) = Self.split(arguments)
		switch name.lowercased() {
		case "", "list":
			let model = ServerPropertiesModel(config: session.config)
			return [String(localized: .IRC.configListHeader(session.config.connectionName))]
				+ ServerConfigField.all.map { Self.describe($0.name, kind: $0.kind, value: $0.read(model)) }
		case "reset":
			guard let field = ServerConfigField.named(value) else { return unknownSetting(value, command: "/serverconfig") }
			guard field.isResettable else {
				return [String(localized: .IRC.configNotResettable(field.name, "/serverconfig \(field.name)"))]
			}
			let defaults = ServerPropertiesModel(config: ServerConfig())
			return setServerField(field, to: field.kind == .secret ? "" : field.read(defaults), on: session)
		default:
			guard let field = ServerConfigField.named(name) else { return unknownSetting(name, command: "/serverconfig") }
			if field.kind == .secret {
				guard value.isEmpty else {
					return [String(localized: .IRC.configSecretOnCommandLine("/serverconfig \(field.name)"))]
				}
				askForSecret(title: Self.secretTitle(field.name), on: session) { session, secret in
					self.setServerField(field, to: secret, on: session)
				}
				return []
			}
			guard value.isEmpty == false else {
				return [Self.describe(field.name, kind: field.kind, value: field.read(ServerPropertiesModel(config: session.config)))]
			}
			return setServerField(field, to: value, on: session)
		}
	}

	/// Changes one setting and says so. A change that replaces a stored secret
	/// is made, and reported in the console, once the keychain has said what is
	/// there; `replacesSecrets` is that second pass.
	private func setServerField(
		_ field: ServerConfigField,
		to value: String,
		on session: ServerSession,
		replacesSecrets: Bool = false
	) -> [String] {
		let model = ServerPropertiesModel(config: session.config)
		guard field.write(model, value) else {
			return [String(localized: .IRC.configInvalidValue(field.name, value, field.kind.accepted))]
		}
		if let fault = model.validationFault {
			return [fault.message]
		}
		guard let config = model.submittedConfig() else { return [] }
		let written = session.config.pendingKeychainEdits
		let edits = config.pendingKeychainEdits.filter { written[$0.key] != $0.value }
		guard replacesSecrets || edits.isEmpty else {
			afterReading(edits, on: session) { session in
				self.setServerField(field, to: value, on: session, replacesSecrets: true)
			}
			return []
		}
		editor.apply(server: config, to: session)
		return [Self.changed(field.name, kind: field.kind, value: field.read(model))]
	}

	/// Saves edits that replace stored secrets, unless the keychain cannot say
	/// what one of them would replace.
	private func afterReading(
		_ edits: KeychainPersistence.Edits,
		on session: ServerSession,
		save: @escaping @MainActor (ServerSession) -> [String]
	) {
		Task { [weak session, readSecrets] in
			let error = await KeychainReadError.blocking(edits, read: readSecrets)
			guard let session else { return }
			for line in error.map({ [$0.saveFailureMessage] }) ?? save(session) {
				session.printDebugInformation(line)
			}
		}
	}

	// MARK: - Channel

	func performChannelConfiguration(_ arguments: String, on session: ServerSession, target: Conversation?) -> [String] {
		var (first, rest) = Self.split(arguments)
		let channel: Conversation?
		if session.stringIsChannelName(first) {
			channel = session.findConversation(first)
			(first, rest) = Self.split(rest)
		} else {
			channel = target?.isChannel == true ? target : nil
		}
		guard let channel, channel.isChannel,
		      session.config.conversationList.contains(where: { $0.uniqueIdentifier == channel.uniqueIdentifier })
		else {
			return [String(localized: .IRC.channelConfigNeedsChannel)]
		}
		switch first.lowercased() {
		case "", "list":
			let model = channelModel(for: channel, on: session)
			return [String(localized: .IRC.configListHeader(channel.name))]
				+ ChannelConfigField.all.map { Self.describe($0.name, kind: $0.kind, value: $0.read(model)) }
		case "reset":
			guard let field = ChannelConfigField.named(rest) else { return unknownSetting(rest, command: "/channelconfig") }
			let defaults = ChannelPropertiesModel(config: ConversationConfig.seed(withName: channel.name))
			return setChannelField(field, to: field.kind == .secret ? "" : field.read(defaults), on: channel, session: session)
		default:
			guard let field = ChannelConfigField.named(first) else { return unknownSetting(first, command: "/channelconfig") }
			if field.kind == .secret {
				guard rest.isEmpty else {
					return [String(localized: .IRC.configSecretOnCommandLine("/channelconfig \(channel.name) \(field.name)"))]
				}
				askForSecret(
					title: String(localized: .ChannelProperties.channelKeyPlaceholder), on: session
				) { [weak channel] session, secret in
					guard let channel else { return [] }
					return self.setChannelField(field, to: secret, on: channel, session: session)
				}
				return []
			}
			guard rest.isEmpty == false else {
				return [Self.describe(field.name, kind: field.kind, value: field.read(channelModel(for: channel, on: session)))]
			}
			return setChannelField(field, to: rest, on: channel, session: session)
		}
	}

	private func channelModel(for channel: Conversation, on session: ServerSession) -> ChannelPropertiesModel {
		ChannelPropertiesModel(
			config: channel.config,
			session: session,
			siblingNames: ChannelPropertiesSheet.siblingNames(
				in: session.config.conversationList, excluding: channel.uniqueIdentifier
			)
		)
	}

	private func setChannelField(
		_ field: ChannelConfigField,
		to value: String,
		on channel: Conversation,
		session: ServerSession,
		replacesSecrets: Bool = false
	) -> [String] {
		let model = channelModel(for: channel, on: session)
		guard field.write(model, value) else {
			return [String(localized: .IRC.configInvalidValue(field.name, value, field.kind.accepted))]
		}
		if let fault = model.validationFault {
			return [fault.message]
		}
		let config = model.submittedConfig
		guard replacesSecrets || config.pendingSecretKey == channel.config.pendingSecretKey else {
			afterReading(config.pendingKeychainEdits, on: session) { [weak channel] session in
				guard let channel else { return [] }
				return self.setChannelField(field, to: value, on: channel, session: session, replacesSecrets: true)
			}
			return []
		}
		editor.apply(channel: config, to: channel)
		return [Self.changed(field.name, kind: field.kind, value: field.read(model))]
	}

	// MARK: - Nickname colour

	func setNicknameColor(_ value: String, for nickname: String) -> [String] {
		if value.lowercased() == "reset" {
			NicknameColors.setOverride(nil, for: nickname)
			editor.nicknameColorsChanged()
			return [String(localized: .IRC.nicknameColorReset(nickname))]
		}
		guard let color = Self.color(fromHex: value) else {
			return [String(localized: .IRC.nicknameColorInvalid(value))]
		}
		NicknameColors.setOverride(color, for: nickname)
		editor.nicknameColorsChanged()
		return [String(localized: .IRC.nicknameColorPinned(nickname, value.lowercased()))]
	}

	/// `#rrggbb`, with or without the hash.
	static func color(fromHex text: String) -> NSColor? {
		let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
		/* `UInt32` also reads a sign, which is no part of a colour. */
		guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else { return nil }
		return NSColor(
			srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
			green: CGFloat((value >> 8) & 0xFF) / 255,
			blue: CGFloat(value & 0xFF) / 255,
			alpha: 1
		)
	}

	// MARK: - Shared

	/// The question asking for a secret setting, in a secure field.
	static func secretRequest(title: String, connectionName: String) -> AlertRequest {
		AlertRequest(
			title: title,
			body: String(localized: .IRC.configSecretPromptBody(connectionName)),
			defaultButton: PromptStrings.Action.save,
			alternateButton: PromptStrings.Action.cancel,
			field: .secure(placeholder: title),
			keywords: [.default: .submit, .alternate: .cancel]
		)
	}

	/// Asks for a secret setting in a secure field and saves what comes back.
	private func askForSecret(
		title: String,
		on session: ServerSession,
		save: @escaping @MainActor (ServerSession, String) -> [String]
	) {
		session.requestAnswer(
			Self.secretRequest(title: title, connectionName: session.config.connectionName),
			boundToConnection: false,
			unattended: .alternate
		) { session, answer in
			guard answer.response == .default, let secret = answer.text else { return }
			for line in save(session, secret) {
				session.printDebugInformation(line)
			}
		}
	}

	private static func secretTitle(_ name: String) -> String {
		switch name {
		case "server-password": String(localized: .ServerProperties.serverPassword)
		case "nickname-password": String(localized: .ServerProperties.nickservOrSaslPassword)
		case "proxy-password": String(localized: .IRC.configProxyPasswordTitle)
		default: String(localized: .ServerProperties.saslBearerToken)
		}
	}

	private func unknownSetting(_ name: String, command: String) -> [String] {
		[String(localized: .IRC.configUnknownSetting(name, "\(command) list"))]
	}

	private static func describe(_ name: String, kind: ConfigurationValueKind, value: String) -> String {
		kind == .secret ? name : String(localized: .IRC.configSettingValue(name, value))
	}

	private static func changed(_ name: String, kind: ConfigurationValueKind, value: String) -> String {
		kind == .secret || value.isEmpty
			? String(localized: .IRC.configSettingUpdated(name))
			: String(localized: .IRC.configSettingChanged(name, value))
	}

	/// The first word and the rest of the line.
	private static func split(_ text: String) -> (String, String) {
		let trimmed = text.trimmingCharacters(in: .whitespaces)
		guard let space = trimmed.firstIndex(where: \.isWhitespace) else { return (trimmed, "") }
		return (String(trimmed[..<space]), trimmed[space...].trimmingCharacters(in: .whitespaces))
	}
}
