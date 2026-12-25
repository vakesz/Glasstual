// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** One configuration, as a file carries it.

 An effective value and a deliberately unset key are two different things, so
 the archive records both: `values` is what the source had, `unset` is what it
 had deliberately removed. */
nonisolated struct SettingsArchive: Equatable, Sendable {
	enum Source: Sendable {
		case portable, localRecovery
	}

	static let format = "GlasstualConfiguration"
	static let recoveryFormat = "GlasstualLocalRecovery"
	/** Version 1 of the format, and the only one there is a reader for.

	 A setting or connection field this build does not declare is skipped and
	 counted in ``ignoredKeys``, so a file that differs only in which settings
	 exist needs no version of its own. */
	static let version = 1
	static let maximumBytes = 16 * 1024 * 1024
	/// What an export is offered as, and what an import expects to be handed.
	static let defaultArchiveFilename = "GlasstualPreferences.plist"
	var values: [String: PropertyListValue]
	var unset: Set<String>
	var sessions: [ServerConfig]?
	var ignoredKeys: [String] = []
	/// Only this Mac's own snapshot, or a file read out of the protected
	/// recovery store, may claim local-recovery privileges; everything else is
	/// a file someone handed over.
	var source = Source.portable
	/// An omitted list preserves the target's commands; an included empty list clears them.
	var omittedConnectCommands: Set<String> = []

	func hasSameConfiguration(as other: Self) -> Bool {
		func configurations(_ sessions: [ServerConfig]?) -> [[String: PropertyListValue]]? {
			sessions?.map {
				var config = $0
				/* The last server timestamp moves on its own as messages
				 arrive; it is not something the user configured. */
				config.lastMessageServerTime = 0
				return config.dictionaryValue
			}
		}
		let ownConfigurations = configurations(sessions)
		let otherConfigurations = configurations(other.sessions)
		return values == other.values && unset == other.unset && ownConfigurations == otherConfigurations
	}

	func encoded(includeConnectCommands: Bool = false) throws -> Data {
		guard let sessions else { throw SettingsTransferError.invalidDocument }
		let exported = SettingsSessionArchive.exportable(sessions)
		let configurations = exported.map { session in
			SettingsSessionArchive.portableDictionary(
				session,
				includeConnectCommands: includeConnectCommands
					&& !omittedConnectCommands.contains(session.uniqueIdentifier)
			)
		}
		return try encode(configurations: configurations, format: Self.format)
	}

	/// Only the protected recovery store uses this encoder. Portable export always sanitizes again.
	func recoveryEncoded() throws -> Data {
		guard source == .localRecovery, omittedConnectCommands.isEmpty, let sessions else {
			throw SettingsTransferError.invalidDocument
		}
		return try encode(
			configurations: sessions.map { SettingsSessionArchive.withoutPendingSecrets($0).dictionaryValue },
			format: Self.recoveryFormat
		)
	}

	private func encode(configurations: [[String: PropertyListValue]], format: String) throws -> Data {
		let dictionary: [String: PropertyListValue] = [
			"format": .string(format), "version": .integer(Self.version),
			"preferences": .dictionary(values), "unset": .init(unset.sorted()),
			"clients": .array(configurations.map(PropertyListValue.dictionary)),
		]
		let data = try PropertyListSerialization.data(
			fromPropertyList: dictionary.propertyListObject, format: .xml, options: 0
		)
		guard data.count <= Self.maximumBytes else { throw SettingsTransferError.tooLarge }
		return data
	}

	static func decode(_ data: Data, source: Source = .portable) throws -> Self {
		guard data.count <= maximumBytes else { throw SettingsTransferError.tooLarge }
		let object: Any
		do {
			object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
		} catch { throw SettingsTransferError.invalidDocument }
		var remainingNodes = 200_000
		try checkBounds(object, depth: 0, remaining: &remainingNodes)
		guard let root = [String: PropertyListValue](propertyList: object) else {
			throw SettingsTransferError.invalidDocument
		}
		let expectedFormat = source == .localRecovery ? recoveryFormat : format
		guard root["format"]?.string == expectedFormat, case let .integer(fileVersion) = root["version"], fileVersion >= 1 else {
			throw SettingsTransferError.invalidDocument
		}
		guard fileVersion <= version else { throw SettingsTransferError.unsupportedVersion }
		guard let settings = root["preferences"]?.dictionary,
		      let absent = root["unset"]?.stringArray, Set(absent).count == absent.count,
		      Set(absent).isDisjoint(with: settings.keys), let configurations = root["clients"]
		else { throw SettingsTransferError.invalidDocument }
		/* A declared key the file names in neither list was declared after the
		 file was written. The file says nothing about it: Merge leaves the
		 local value alone and Restore returns it to its registered default,
		 so every key added later keeps older exports and backups readable. */
		var values = settings
		var unset = Set(absent)
		var ignored: Set<String> = []
		for key in Set(values.keys).union(unset) {
			if SettingsKeys.isExcludedFromExport(key) || key == SettingsKeys.Sessions.serverSessions.name {
				ignored.insert(key)
				values.removeValue(forKey: key)
				unset.remove(key)
				continue
			}
			if let value = values[key] {
				guard let coerced = SettingsKeys.coerce(value, forKey: key) else {
					throw SettingsTransferError.invalidValue(key)
				}
				values[key] = coerced
			}
		}
		let decoded = try SettingsSessionArchive.decode(configurations)
		var sessions = decoded.sessions
		ignored.formUnion(decoded.ignoredFields)
		let omitted = Set((configurations.array ?? []).compactMap { value -> String? in
			guard let dictionary = value.dictionary,
			      dictionary[ServerConfig.CodingKeys.loginCommands.rawValue] == nil else { return nil }
			return dictionary[ServerConfig.CodingKeys.uniqueIdentifier.rawValue]?.string
		})
		if source == .localRecovery {
			guard omitted.isEmpty else { throw SettingsTransferError.invalidDocument }
		} else {
			/* Networks of a bouncer account are discovered, never imported: an
			 archive that names one would attach it to an account it does not own. */
			sessions = SettingsSessionArchive.exportable(sessions).map(SettingsSessionArchive.portable)
		}
		return Self(values: values, unset: unset, sessions: sessions, ignoredKeys: ignored.sorted(),
		            source: source, omittedConnectCommands: omitted)
	}

	private static func checkBounds(_ object: Any, depth: Int, remaining: inout Int) throws {
		guard depth <= 32, remaining > 0 else { throw SettingsTransferError.tooLarge }
		remaining -= 1
		if let number = object as? NSNumber, !number.doubleValue.isFinite {
			throw SettingsTransferError.invalidDocument
		}
		if let array = object as? [Any] {
			for value in array {
				try checkBounds(value, depth: depth + 1, remaining: &remaining)
			}
		} else if let dictionary = object as? [String: Any] {
			for value in dictionary.values {
				try checkBounds(value, depth: depth + 1, remaining: &remaining)
			}
		}
	}

	@concurrent
	static func read(from url: URL) async throws -> Self {
		try decode(readData(from: url))
	}

	static func readData(from url: URL) throws -> Data {
		let access = url.startAccessingSecurityScopedResource()
		defer {
			if access {
				url.stopAccessingSecurityScopedResource()
			}
		}
		let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
		guard attributes.isRegularFile == true else { throw SettingsTransferError.invalidDocument }
		guard let size = attributes.fileSize, size <= maximumBytes else { throw SettingsTransferError.tooLarge }
		let handle = try FileHandle(forReadingFrom: url)
		defer { try? handle.close() }
		let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
		guard data.count <= maximumBytes else { throw SettingsTransferError.tooLarge }
		return data
	}
}
