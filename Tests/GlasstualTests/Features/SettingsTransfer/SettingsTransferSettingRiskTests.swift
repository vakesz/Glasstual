// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
@testable import Glasstual
import Testing

/// The settings a file can use to widen trust, which the preview has to name.
@MainActor
@Suite("Settings transfer setting risks")
struct SettingsTransferSettingRiskTests {
	private func settingRisks(
		importing imported: [String: PropertyListValue], over current: [String: PropertyListValue] = [:],
		mode: SettingsTransferMode = .merge
	) throws -> [SettingsRiskyChange] {
		try SettingsTransferPlan(
			archive: SettingsArchive(values: imported, unset: [], sessions: []),
			current: SettingsArchive(values: current, unset: [], sessions: []),
			mode: mode
		).riskyChanges
	}

	private nonisolated struct RiskySetting: CustomTestStringConvertible {
		let name: String
		let risky: PropertyListValue
		let safe: PropertyListValue

		var testDescription: String {
			name
		}
	}

	private nonisolated static let riskySettings = [
		RiskySetting(name: SettingsKeys.Commands.developerMode.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.xdccRequestsAreKnownPeers.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.allowsPrivateNetworkPeers.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.requirePeerCertificate.name, risky: false, safe: true),
		RiskySetting(
			name: SettingsKeys.FileTransfers.requestReplyAction.name,
			risky: .integer(Int(FileTransferRequestBehavior.automaticallyDownload.rawValue)),
			safe: .integer(Int(FileTransferRequestBehavior.openDialog.rawValue))
		),
	]

	@Test("A setting that widens trust is shown when a file brings it in, and only then", arguments: riskySettings)
	private func riskySettingIsShown(_ setting: RiskySetting) throws {
		let risky = [setting.name: setting.risky]
		let safe = [setting.name: setting.safe]

		#expect(try settingRisks(importing: risky, over: safe) == [.setting(name: setting.name)])
		#expect(try settingRisks(importing: safe, over: risky).isEmpty)
		#expect(try settingRisks(importing: risky, over: risky).isEmpty)
	}

	@Test("Every setting with an import risk has a warning for the preview")
	func riskySettingsHaveWarnings() {
		let risky = SettingsKeys.allKeys.filter { $0.importRisk != nil }

		#expect(Set(risky.map(\.name)) == Set(Self.riskySettings.map(\.name)))
		for key in risky {
			#expect(SettingsRiskyChange.setting(name: key.name).previewDescription != key.name)
		}
	}

	@Test("A setting a restored file leaves out is judged by the default it returns to")
	func restoredDefaultIsJudged() throws {
		let key = SettingsKeys.FileTransfers.requirePeerCertificate
		let returnsToRisk = key.defaultValue == false

		let risks = try settingRisks(importing: [:], over: [key.name: .boolean(true)], mode: .restore)
		let expected: [SettingsRiskyChange] = returnsToRisk ? [.setting(name: key.name)] : []
		#expect(risks == expected)
	}
}
