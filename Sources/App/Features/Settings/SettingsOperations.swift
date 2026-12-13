// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import UniformTypeIdentifiers

struct IRCv3ConnectionSummary: Equatable, Identifiable {
	let id: String
	let name: String
	let isConnected: Bool
	let capabilities: [String]
}

/** A Settings operation that failed.

 Each one names itself and says what to do next, so an alert never reports only
 that something went wrong somewhere in Settings. */
enum SettingsOperation {
	case importTranscriptTheme
	case exportTranscriptTheme
	case applyTranscriptTheme
	case selectTranscriptFolder
	case selectDownloadFolder

	var failureTitle: String {
		let resource: LocalizedStringResource = switch self {
		case .importTranscriptTheme: .Settings.failureImportThemeTitle
		case .exportTranscriptTheme: .Settings.failureExportThemeTitle
		case .applyTranscriptTheme: .Settings.failureApplyThemeTitle
		case .selectTranscriptFolder: .Settings.failureTranscriptFolderTitle
		case .selectDownloadFolder: .Settings.failureDownloadFolderTitle
		}
		return String(localized: resource)
	}

	var failureRecovery: String {
		let resource: LocalizedStringResource = switch self {
		case .importTranscriptTheme: .Settings.failureImportThemeRecovery
		case .exportTranscriptTheme: .Settings.failureExportThemeRecovery
		case .applyTranscriptTheme: .Settings.failureApplyThemeRecovery
		case .selectTranscriptFolder: .Settings.failureTranscriptFolderRecovery
		case .selectDownloadFolder: .Settings.failureDownloadFolderRecovery
		}
		return String(localized: resource)
	}
}

/// What stopped one Settings operation, ready to be shown as an alert.
struct SettingsOperationFailure: Equatable {
	let operation: SettingsOperation
	/// What went wrong, in the words of whatever refused the work.
	let reason: String

	var title: String {
		operation.failureTitle
	}

	var message: String {
		"\(reason)\n\n\(operation.failureRecovery)"
	}
}

enum SettingsImportRequest {
	case transcriptTheme
	case transcriptFolder
	case downloadFolder

	var allowedContentTypes: [UTType] {
		switch self {
		case .transcriptTheme: [.propertyList]
		case .transcriptFolder, .downloadFolder: [.folder]
		}
	}

	/// What the alert says the user was doing when the chosen file or folder
	/// turned out to be unusable.
	var operation: SettingsOperation {
		switch self {
		case .transcriptTheme: .importTranscriptTheme
		case .transcriptFolder: .selectTranscriptFolder
		case .downloadFolder: .selectDownloadFolder
		}
	}
}
