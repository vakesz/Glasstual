// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated struct SettingsRecoveryBackup: Identifiable, Equatable, Sendable {
	let url: URL
	let created: Date
	var id: URL {
		url
	}
}

/// One launch repair: the stored settings it could not read, by name.
nonisolated struct SettingsRepairRecord: Identifiable, Equatable, Sendable {
	let url: URL
	let created: Date
	let names: [String]
	var id: URL {
		url
	}
}

/// Backups survive process exit. Only this directory's own archives are pruned.
actor SettingsRecoveryStore {
	private nonisolated static let backupPrefix = "Configuration-"

	let directory: URL

	init(directory: URL) {
		self.directory = directory
	}

	private var folder: SettingsProtectedFolder {
		SettingsProtectedFolder(url: directory)
	}

	func backups() throws -> [SettingsRecoveryBackup] {
		try folder.files(prefix: Self.backupPrefix).map { SettingsRecoveryBackup(url: $0.url, created: $0.created) }
	}

	/// What the launch repair replaced, newest first. A repair file holds stored
	/// values as they were refused, so it is shown and never offered to restore.
	func repairs() throws -> [SettingsRepairRecord] {
		try folder.files(prefix: SettingsLaunchRepair.backupPrefix).map { file in
			let values = (try? SettingsArchive.readData(from: file.url))
				.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
			return SettingsRepairRecord(url: file.url, created: file.created, names: values?.keys.sorted() ?? [])
		}
	}

	func save(_ archive: SettingsArchive) throws -> SettingsRecoveryBackup {
		let data = try archive.recoveryEncoded()
		// Prove the recovery document is readable before permitting any destructive work.
		_ = try SettingsArchive.decode(data, source: .localRecovery)
		let url = try folder.write(data, named: "\(Self.backupPrefix)\(UUID().uuidString).plist")
		try folder.prune(prefix: Self.backupPrefix, keeping: url)
		return SettingsRecoveryBackup(url: url, created: Date())
	}

	/// A file cannot grant itself local-recovery privileges by declaring a format string.
	/// Only this store's private, regular files may restore local certificate references.
	func read(_ backup: SettingsRecoveryBackup) throws -> SettingsArchive {
		let url = backup.url.standardizedFileURL
		guard url.deletingLastPathComponent() == directory.standardizedFileURL,
		      url.lastPathComponent.hasPrefix(Self.backupPrefix), url.pathExtension == "plist"
		else {
			throw SettingsTransferError.invalidDocument
		}
		let linkValues = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
		guard linkValues.isSymbolicLink != true else {
			throw CocoaError(.fileReadNoPermission)
		}
		let files = FileManager.default
		let folderAttributes = try files.attributesOfItem(atPath: directory.path)
		let attributes = try files.attributesOfItem(atPath: url.path)
		guard folderAttributes[.type] as? FileAttributeType == .typeDirectory,
		      (folderAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
		      attributes[.type] as? FileAttributeType == .typeRegular,
		      (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600
		else {
			throw CocoaError(.fileReadNoPermission)
		}
		return try SettingsArchive.decode(SettingsArchive.readData(from: url), source: .localRecovery)
	}
}
