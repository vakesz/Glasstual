// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

nonisolated struct SettingsTransferPlan: Sendable {
	let before: SettingsArchive
	let result: SettingsArchive
	let changedKeys: [String]
	let removedKeys: [String]
	let addedSessions: [String]
	let updatedSessions: [String]
	let removedSessions: [String]
	let riskyChanges: [SettingsRiskyChange]
	let mode: SettingsTransferMode

	init(
		archive: SettingsArchive, current: SettingsArchive, mode: SettingsTransferMode,
		readSecret: SettingsCredentialDestinations.ReadSecret = { $0.passwordRead }
	) throws {
		before = current
		self.mode = mode
		var result = current
		if mode == .restore {
			// A key the file does not name is written as absent, which reads back
			// as its registered default.
			result.values = archive.values
			result.unset = archive.unset
		} else {
			/* Merge only writes what the file carries. `unset` is where a snapshot
			 records a list the source never created — its rules, its
			 highlight words — and that is no reason to delete this Mac's. */
			result.values.merge(archive.values) { _, imported in imported }
			result.unset.subtract(archive.values.keys)
		}
		for key in SettingsKeys.allKeys {
			if let value = result.effectiveValue(of: key), !key.isValid(value, in: result.values) {
				throw SettingsTransferError.invalidValue(key.name)
			}
		}
		let currentSessions = current.sessions ?? []
		var sessionRisks: [SettingsRiskyChange] = []
		var importedSessions: [ServerConfig] = []
		for imported in archive.sessions ?? [] {
			let identifier = imported.uniqueIdentifier
			// A backup this app wrote itself is restoring its own history and
			// keeps its identifiers.
			var session = archive.source == .portable
				? try SettingsCredentialDestinations.safelyIdentified(
					imported, among: currentSessions, alongside: importedSessions, readSecret: readSecret
				)
				: imported
			let known = currentSessions.first { $0.uniqueIdentifier == session.uniqueIdentifier }
			if archive.omittedConnectCommands.contains(identifier) {
				session.loginCommands = known?.loginCommands ?? []
			}
			if archive.source == .portable {
				session.identityClientSideCertificate = known?.identityClientSideCertificate
				/* A network an earlier import made is compared with what it is
				 now, and one this import makes with the network it was named after. */
				let isNewNetwork = known == nil && session.uniqueIdentifier != identifier
				sessionRisks.append(contentsOf: Self.endpointRisks(
					existing: known ?? currentSessions.first { $0.uniqueIdentifier == identifier },
					imported: session,
					reidentifiedAs: isNewNetwork ? mode : nil
				))
			}
			session.autoConnect = false
			importedSessions.append(session)
		}
		var sessions = mode == .restore ? [] : currentSessions
		for session in importedSessions {
			if let index = sessions.firstIndex(where: { $0.uniqueIdentifier == session.uniqueIdentifier }) {
				sessions[index] = session
			} else {
				sessions.append(session)
			}
		}
		result.sessions = sessions
		self.result = result
		/* Compared as the stores would read them back: a snapshot records a
		 registered key's default as its value, so writing a key absent is only a
		 change when this Mac holds something other than that default. */
		func effective(_ values: [String: PropertyListValue], _ name: String) -> PropertyListValue? {
			values[name] ?? SettingsKeys.key(named: name)?.registeredDefault
		}
		changedKeys = Set(current.values.keys).union(result.values.keys).filter {
			effective(current.values, $0) != effective(result.values, $0)
		}.sorted()
		removedKeys = changedKeys.filter { result.values[$0] == nil }
		addedSessions = sessions
			.filter { session in !currentSessions.contains { $0.uniqueIdentifier == session.uniqueIdentifier } }
			.map(\.connectionName)
		updatedSessions = sessions.filter { session in
			currentSessions.contains { $0.uniqueIdentifier == session.uniqueIdentifier && $0 != session }
		}.map(\.connectionName)
		removedSessions = currentSessions
			.filter { session in !sessions.contains { $0.uniqueIdentifier == session.uniqueIdentifier } }
			.map(\.connectionName)
		riskyChanges = sessionRisks + Self.riskyChanges(from: current, to: result)
	}
}

extension SettingsTransferPlan {
	/// Writes this plan's result into `stores`.
	func apply(to stores: SettingsStores, persistSessions: Bool = true) {
		for name in changedKeys {
			let key = UntypedSettingsKey(name, storage: SettingsKeys.storage(for: name))
			stores.set(result.values[name], for: key)
		}
		if persistSessions {
			stores.set(
				.array((result.sessions ?? []).map { .dictionary($0.dictionaryValue) }),
				for: SettingsKeys.Sessions.serverSessions
			)
		}
	}
}
