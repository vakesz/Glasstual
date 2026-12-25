// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Recovery is visible every time Settings opens, not only in a transient alert.
struct SettingsRecoverySection: View {
	@Bindable var session = SettingsTransferSession.shared
	@State private var importRequest = PendingFileRequest<Void>()
	@State private var choosingExportOptions = false
	@State private var exportTask: Task<Void, Never>?

	/// The export this section's Save panel offers.
	private var exportedData: Data? {
		session.host == .settings ? session.exportedData : nil
	}

	var body: some View {
		let importRequestID = importRequest.request?.id
		Section {
			HStack {
				Button(.SettingsTransfer.importConfiguration) {
					session.host = .settings
					importRequest.present()
				}
				.accessibilityIdentifier(AccessibilityIdentifier.settingsImport)
				Button(.SettingsTransfer.exportConfiguration) {
					session.host = .settings
					choosingExportOptions = true
				}
				.accessibilityIdentifier(AccessibilityIdentifier.settingsExport)
			}
			.disabled(session.canStart == false || importRequest.request != nil || choosingExportOptions)
			ForEach(session.backups) { backup in
				LabeledContent {
					Button(.SettingsTransfer.previewBackup) {
						session.host = .settings
						Task { await session.prepareRecovery(backup) }
					}
					.disabled(session.canStart == false)
					.accessibilityIdentifier(AccessibilityIdentifier.settingsRecoveryPreview)
				} label: {
					Text(backup.created, format: .dateTime.year().month().day().hour().minute().second())
				}
			}
			ForEach(session.repairs) { repair in
				LabeledContent {
					Button(.SettingsTransfer.showBackups) {
						SystemHandoff.reveal([repair.url])
					}
				} label: {
					Text(.SettingsTransfer.repairedSettingsReset)
					Text(repair.created, format: .dateTime.year().month().day().hour().minute())
					Text(verbatim: repair.names.map { SettingsKeys.displayName(forKeyNamed: $0) ?? $0 }
						.formatted(.list(type: .and)))
				}
			}
			if let newest = session.backups.first {
				/* Reveal the newest backup rather than opening the folder: the
				 Finder window comes up with the file selected, and a folder URL
				 handed to the workspace is a document the workspace opens. */
				Button(.SettingsTransfer.showBackups) {
					SystemHandoff.reveal([newest.url])
				}
			}
		} header: {
			Text(.SettingsTransfer.settingsAndRecovery)
		} footer: {
			Text(.SettingsTransfer.backupsNotice)
		}
		.task { await session.refreshBackups() }
		.modifier(SettingsExportOptionsPresentation(
			isPresented: $choosingExportOptions,
			export: export
		))
		.fileImporter(
			isPresented: PendingFileRequest<Void>.presentation($importRequest),
			allowedContentTypes: [.propertyList]
		) { result in
			guard let importRequestID, importRequest.complete(importRequestID) != nil else { return }
			switch result {
			case let .success(url): Task { await session.prepareImport(from: url) }
			case let .failure(error): session.report(error)
			}
		}
		.fileExporter(
			// The panel reports its end through its two handlers.
			isPresented: Binding(get: { exportedData != nil }, set: { _ in }),
			item: exportedData.map(PropertyListExport.init(data:)),
			contentTypes: [.propertyList],
			defaultFilename: SettingsArchive.defaultArchiveFilename,
			onCompletion: session.completeExport,
			onCancellation: abandonExport
		)
		.fileDialogDefaultDirectory(ApplicationPaths.reviewFileDialogURL)
		.onDisappear {
			exportTask?.cancel()
			if session.host == .settings {
				abandonExport()
			}
		}
	}

	private func export(includeConnectCommands: Bool) {
		guard session.canStart else { return }
		session.host = .settings
		exportTask = Task {
			do {
				_ = try await session.exportData(includeConnectCommands: includeConnectCommands)
			} catch is CancellationError {
				// The section went away while the export was being prepared.
			} catch { session.report(error) }
		}
	}

	/// Ends an export that is waiting for its Save panel. Nothing else is
	/// touched, so this is safe to call when there is none.
	private func abandonExport() {
		session.completeExport(.failure(CocoaError(.userCancelled)))
	}
}
