// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// CPU work leaves the calling actor without creating an independent task.
nonisolated enum SettingsTransferPreparation {
	@concurrent
	static func plans(archive: SettingsArchive,
	                  current: SettingsArchive) async throws -> [SettingsTransferMode: SettingsTransferPlan]
	{
		try Task.checkCancellation()
		var plans: [SettingsTransferMode: SettingsTransferPlan] = [:]
		var firstFailure: (any Error)?
		for mode in SettingsTransferMode.allCases {
			do {
				plans[mode] = try SettingsTransferPlan(archive: archive, current: current, mode: mode)
			} catch {
				if firstFailure == nil {
					firstFailure = error
				}
			}
		}
		try Task.checkCancellation()
		guard plans.isEmpty == false else { throw firstFailure ?? SettingsTransferError.invalidDocument }
		return plans
	}

	@concurrent
	static func plan(archive: SettingsArchive, current: SettingsArchive,
	                 mode: SettingsTransferMode) async throws -> SettingsTransferPlan
	{
		try Task.checkCancellation()
		let plan = try SettingsTransferPlan(archive: archive, current: current, mode: mode)
		try Task.checkCancellation()
		return plan
	}

	@concurrent
	static func export(_ snapshot: SettingsArchive, includeConnectCommands: Bool) async throws -> Data {
		try Task.checkCancellation()
		let data = try snapshot.encoded(includeConnectCommands: includeConnectCommands)
		let decoded = try SettingsArchive.decode(data)
		_ = try SettingsTransferPlan(archive: decoded, current: snapshot, mode: .restore)
		try Task.checkCancellation()
		return data
	}
}
