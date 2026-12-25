// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated enum SettingsTransferError: LocalizedError {
	case invalidDocument
	case unsupportedVersion
	case tooLarge
	case invalidValue(String)
	/// A server entry's WebSocket path could not be sent as a request target.
	case invalidWebSocketPath
	case stalePreview
	case connectionsDidNotClose
	case busy

	var errorDescription: String? {
		switch self {
		case .invalidDocument: String(localized: .SettingsTransfer.fileIsNotAValidConfigurationSnapshot)
		case .unsupportedVersion: String(localized: .SettingsTransfer.configurationSnapshotUsesANewerFormat)
		case .tooLarge: String(localized: .SettingsTransfer.configurationFileExceedsSizeLimit)
		case .invalidValue: String(localized: .SettingsTransfer.invalidValue)
		case .invalidWebSocketPath: String(localized: .SettingsTransfer.importInvalidWebSocketPath)
		case .stalePreview: String(localized: .SettingsTransfer.configurationChangedAfterPreview)
		case .connectionsDidNotClose: String(localized: .SettingsTransfer.serversDidNotDisconnect)
		case .busy: String(localized: .SettingsTransfer.configurationTransferInProgress)
		}
	}
}
