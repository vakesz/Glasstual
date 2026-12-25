// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import ConnectionCore
import Foundation

/// Archive validation is stricter than launch-time migration, which deliberately
/// falls back after malformed fields. No malformed field may silently become a default here.
nonisolated enum SettingsSessionArchive {
	/// A configuration stripped of everything that only means something in this
	/// user account. Whether the connect commands travel is the dictionary's
	/// decision, not this one: see ``portableDictionary(_:includeConnectCommands:)``.
	static func portable(_ config: ServerConfig) -> ServerConfig {
		var config = withoutPendingSecrets(config)
		config.identityClientSideCertificate = nil
		return config
	}

	/** The one place that decides how an export withholds connect commands.

	 They are withheld by removing the key, never by writing an empty list: an
	 omitted list preserves the target's commands, while an included empty list
	 clears them. */
	static func portableDictionary(_ config: ServerConfig,
	                               includeConnectCommands: Bool = false) -> [String: PropertyListValue]
	{
		var dictionary = portable(config).dictionaryValue
		if !includeConnectCommands {
			dictionary.removeValue(forKey: ServerConfig.CodingKeys.loginCommands.rawValue)
		}
		return dictionary
	}

	/** The away nickname's unset state is not meaningful in an archive: a
	 configuration that never had one and one whose field was cleared are the
	 same configuration, so both archive as the empty string and compare
	 equal. */
	static func normalizingAwayNickname(_ config: ServerConfig) -> ServerConfig {
		var config = config
		config.awayNickname = config.awayNickname ?? ""
		return config
	}

	/// Keep local authentication configuration, but never read or archive Keychain contents.
	static func withoutPendingSecrets(_ config: ServerConfig) -> ServerConfig {
		var config = normalizingAwayNickname(config)
		config.pendingNicknamePassword = .unchanged
		config.pendingProxyPassword = .unchanged
		config.pendingSASLSigningKey = .unchanged
		config.pendingSASLBearerToken = .unchanged
		config.serverList = config.serverList.map {
			var server = $0
			server.pendingServerPassword = .unchanged
			return server
		}
		config.conversationList = config.conversationList.map {
			var conversation = $0
			conversation.pendingSecretKey = .unchanged
			// A timed mute is the state of this Mac today, not a setting.
			conversation.mutedUntil = nil
			return conversation
		}
		return config
	}

	/** The connections a portable export carries.

	 A bouncer network is made by discovery from its account connection, which
	 is what an export keeps; the networks are found again when that connects. */
	static func exportable(_ sessions: [ServerConfig]) -> [ServerConfig] {
		sessions.filter { $0.bouncerNetwork == nil }
	}

	/** The stored connections, and the names of the fields this build does not
	 declare.

	 An undeclared field is left out and named, the way an undeclared setting
	 is, so a file written by a build with other settings still imports. A
	 declared field with a value it cannot hold rejects the document. */
	static func decode(_ value: PropertyListValue) throws -> (sessions: [ServerConfig], ignoredFields: Set<String>) {
		guard let array = value.array, array.count <= 1000 else { throw SettingsTransferError.invalidDocument }
		var identifiers: Set<String> = []
		var ignored: Set<String> = []
		let sessions = try array.map { value in
			guard let dictionary = value.dictionary else { throw SettingsTransferError.invalidDocument }
			let validated = try validate(dictionary, kind: .session, ignoring: &ignored)
			guard let config = PropertyListModel.decode(ServerConfig.self, from: validated),
			      identifiers.insert(config.uniqueIdentifier).inserted,
			      config.proxyPort > 0,
			      config.floodControlDelayTimerInterval >= ServerConfigDefaults.minimumFloodDelay,
			      config.floodControlDelayTimerInterval <= ServerConfigDefaults.maximumFloodDelay,
			      config.floodControlMaximumMessages >= ServerConfigDefaults.minimumFloodMessages,
			      config.floodControlMaximumMessages <= ServerConfigDefaults.maximumFloodMessages,
			      config.lastMessageServerTime.isFinite,
			      config.highlightList.count == archivedHighlightCount(in: validated),
			      Set(config.conversationList.map(\.name)).count == config.conversationList.count
			else { throw SettingsTransferError.invalidValue(SettingsKeys.Sessions.serverSessions.name) }
			return withoutPendingSecrets(config)
		}
		return (sessions, ignored)
	}

	/// A highlight entry the decoder dropped is a rejected archive, not a
	/// shorter list, so the counts have to match before the value is accepted.
	private static func archivedHighlightCount(in validated: [String: PropertyListValue]) -> Int {
		validated[ServerConfig.CodingKeys.highlightList.rawValue]?.array?.count ?? 0
	}

	private static func validate(
		_ dictionary: [String: PropertyListValue],
		kind: SettingsArchiveRecord,
		ignoring ignored: inout Set<String>
	) throws -> [String: PropertyListValue] {
		if let name = kind.identifierName {
			guard let identifier = dictionary[name]?.string, !identifier.isEmpty else {
				throw SettingsTransferError.invalidValue(name)
			}
		}
		var result: [String: PropertyListValue] = [:]
		for (name, value) in dictionary {
			guard let field = kind.field(named: name) else {
				ignored.insert(name)
				continue
			}
			let coerced: PropertyListValue?
			switch field {
			case .momentary: continue
			case .text: coerced = value.string.map(PropertyListValue.string)
			case .flag: coerced = SettingsKey(name, default: false).coerce(value)
			case .unsigned: coerced = SettingsKey(name, default: UInt(0)).coerce(value)
			case .port: coerced = SettingsKey(name, default: UInt16(1), validation: { $0 > 0 }).coerce(value)
			case .real: coerced = SettingsKey(name, default: 0.0).coerce(value)
			case .bytes: coerced = value.data.map(PropertyListValue.data)
			case .texts: coerced = value.stringArray.map(PropertyListValue.init)
			case let .nested(record):
				guard let entry = value.dictionary else { throw SettingsTransferError.invalidValue(name) }
				coerced = try .dictionary(validate(entry, kind: record, ignoring: &ignored))
			case let .records(record):
				guard let array = value.array else { throw SettingsTransferError.invalidValue(name) }
				var identifiers: Set<String> = []
				coerced = try .array(array.map {
					guard let entry = $0.dictionary,
					      let identifier = record.identifierName.flatMap({ entry[$0]?.string }),
					      identifiers.insert(identifier).inserted
					else { throw SettingsTransferError.invalidValue(name) }
					return try .dictionary(validate(entry, kind: record, ignoring: &ignored))
				})
			}
			guard let coerced else { throw SettingsTransferError.invalidValue(name) }
			result[name] = coerced
		}
		try validateDomain(result, kind: kind)
		return result
	}

	private static func validateDomain(_ values: [String: PropertyListValue], kind: SettingsArchiveRecord) throws {
		let record = ArchivedValues(values: values)
		if kind == .server, let path = record.text(ServerEndpoint.CodingKeys.webSocketPath),
		   ServerTransport.isValidWebSocketPath(path) == false
		{
			throw SettingsTransferError.invalidWebSocketPath
		}
		let valid = switch kind {
		case .session: sessionIsValid(record)
		case .server:
			isHostOrName(record.text(ServerEndpoint.CodingKeys.serverAddress))
				&& record.text(ServerEndpoint.CodingKeys.transport).map { ServerTransport(rawValue: $0) != nil } != false
		case .channel:
			isHostOrName(record.text(ConversationConfig.CodingKeys.name))
				&& record.unsigned(ConversationConfig.CodingKeys.type).map { ConversationKind(rawValue: $0) != nil } != false
				&& record.text(ConversationConfig.CodingKeys.generalEventMessageDisplay)
				.map { GeneralEventMessageDisplay(rawValue: $0) != nil } != false
				&& record.text(ConversationConfig.CodingKeys.notificationLevel)
				.map { NotificationLevel(rawValue: $0) != nil } != false
		case .highlight: record.text(HighlightMatchCondition.CodingKeys.matchKeyword)?.isEmpty == false
		case .ignore: record.unsigned(AddressBookEntry.CodingKeys.entryType)
			.map { AddressBookEntryKind(rawValue: $0) != nil } != false
		case .binding:
			record.text(BouncerNetworkBinding.CodingKeys.parentIdentifier)?.isEmpty == false
				&& record.text(BouncerNetworkBinding.CodingKeys.networkIdentifier)?.isEmpty == false
		case .profile: true
		}
		guard valid else { throw SettingsTransferError.invalidValue(SettingsKeys.Sessions.serverSessions.name) }
	}

	private static func sessionIsValid(_ record: ArchivedValues) -> Bool {
		typealias Keys = ServerConfig.CodingKeys
		return (record.unsigned(Keys.dictionaryVersion) ?? 0) <= ServerConfigDefaults.dictionaryVersion
			// Validate the archive before the decoder clamps this delay.
			&& record.number(Keys.autojoinDelayAfterConnectCommands).map {
				(0 ... ServerConfigDefaults.maximumAutojoinConnectCommandDelay).contains($0)
			} != false
			&& record.text(Keys.sidebarColor).map { ServerIdentityStyle.Color(rawValue: $0) != nil } != false
			&& record.text(Keys.sidebarIcon).map { ServerIdentityStyle.Icon(rawValue: $0) != nil } != false
			&& record.unsigned(Keys.addressType).map { ConnectionAddressKind(rawValue: $0) != nil } != false
			&& record.unsigned(Keys.proxyType).map { ConnectionProxyKind(rawValue: $0) != nil } != false
			&& record.unsigned(Keys.cipherSuites).map { CipherSuiteCollection(rawValue: $0) != nil } != false
	}

	private static func isHostOrName(_ value: String?) -> Bool {
		value.map { !$0.isEmpty && !$0.contains(where: \.isWhitespace) } == true
	}

	/// One validated record, read by the keys its model declares.
	private struct ArchivedValues {
		let values: [String: PropertyListValue]

		func text(_ key: some CodingKey) -> String? {
			values[key.stringValue]?.string
		}

		func number(_ key: some CodingKey) -> Double? {
			values[key.stringValue]?.double
		}

		func unsigned(_ key: some CodingKey) -> UInt? {
			values[key.stringValue].flatMap { UInt.settingValue(from: $0.propertyListObject) }
		}
	}
}
