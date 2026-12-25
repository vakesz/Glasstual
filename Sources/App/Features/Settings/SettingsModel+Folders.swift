// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

private let settingsLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "SettingsModel"
)

/// The folders transcripts and downloads are written to, and what a finished
/// file panel does with the item it returns.
extension SettingsModel {
	func refreshFolders() {
		transcriptFolder = TranscriptFolderAccess.folderURL
		downloadFolder = fileTransfers.downloadDestinationURL
		usesCustomDownloadFolder = fileTransfers.hasCustomDownloadDestination
	}

	func selectTranscriptFolder() {
		fileRequest.present(.transcriptFolder)
	}

	func clearTranscriptFolder() {
		setTranscriptFolder(nil)
	}

	func selectDownloadFolder() {
		fileRequest.present(.downloadFolder)
	}

	func clearDownloadFolder() {
		fileTransfers.setDownloadDestinationURL(nil)
		refreshFolders()
	}

	func completeImport(_ result: Result<URL, any Error>, request: SettingsImportRequest) {
		do {
			let url = try result.get()

			switch request {
			case .transcriptTheme:
				importTranscriptTheme(from: url)
			case .transcriptFolder:
				try withSecurityScopedAccess(to: url) {
					try setTranscriptFolder(securityScopedBookmark(for: url))
				}
			case .downloadFolder:
				try withSecurityScopedAccess(to: url) {
					try fileTransfers.setDownloadDestinationURL(
						securityScopedBookmark(for: url)
					)
					refreshFolders()
				}
			}
		} catch {
			// A closed file panel is the user saying "nothing", not a failure.
			guard (error as? CocoaError)?.code != .userCancelled else { return }
			report(error, from: request.operation)
		}
	}

	/// Bookmarking a chosen folder needs the panel's security-scoped access for
	/// the length of the call.
	private func withSecurityScopedAccess<Value>(to url: URL, _ body: () throws -> Value) rethrows -> Value {
		let accessWasGranted = url.startAccessingSecurityScopedResource()
		defer {
			if accessWasGranted {
				url.stopAccessingSecurityScopedResource()
			}
		}

		return try body()
	}

	private func setTranscriptFolder(_ bookmark: Data?) {
		if TranscriptFolderAccess.setBookmark(bookmark) == false {
			dependencies.fileLogAlerts.report(.folderUnavailable)
		}
		dependencies.chatServices.chatSession?.refreshEnvironmentSettings()
		dependencies.reloads.perform(.logTranscripts)
		refreshFolders()
	}

	private func securityScopedBookmark(for url: URL) throws -> Data {
		do {
			return try url.bookmarkData(
				options: .withSecurityScope,
				includingResourceValuesForKeys: nil,
				relativeTo: nil
			)
		} catch {
			settingsLogger.error(
				"Failed to retain access to the chosen folder: \(error.localizedDescription, privacy: .public)"
			)
			throw error
		}
	}
}
