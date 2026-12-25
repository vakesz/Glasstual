// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import UniformTypeIdentifiers

/** Importing and exporting the settings archive from the main window.

 The archive's import panel, its export panel, the options sheet in front of
 the export and the progress the session reports are one flow with four pieces
 of state, and they have nothing to do with the rest of the window. The window
 owns one of these and hands it to a modifier; `SettingsTransferSession` is
 shared with the Settings window, which is why the host is stamped before the
 panel opens. */
@MainActor
@Observable
final class MainWindowSettingsTransferModel {
	let session: SettingsTransferSession

	fileprivate var importRequest = PendingFileRequest<Void>()
	fileprivate var isChoosingExportOptions = false

	init(session: SettingsTransferSession) {
		self.session = session
	}

	/// The export this window's Save panel offers.
	fileprivate var exportedData: Data? {
		session.host == .mainWindow ? session.exportedData : nil
	}

	func requestImport() {
		guard importRequest.request == nil, session.canStart else { return }
		session.host = .mainWindow
		importRequest.present()
	}

	func requestExport() {
		guard session.canStart, isChoosingExportOptions == false else { return }
		session.host = .mainWindow
		isChoosingExportOptions = true
	}

	fileprivate func completeImport(_ result: Result<URL, Error>, requestID: UUID) {
		guard importRequest.complete(requestID) != nil else { return }
		switch result {
		case let .success(url):
			Task { await session.prepareImport(from: url) }
		case let .failure(error):
			session.report(error)
		}
	}

	fileprivate func export(includeConnectCommands: Bool) {
		guard session.canStart else { return }
		session.host = .mainWindow
		Task {
			do {
				_ = try await session.exportData(includeConnectCommands: includeConnectCommands)
			} catch {
				session.report(error)
			}
		}
	}
}

/// The two panels, the options sheet and the session's own presentation, as one
/// modifier on the window's root view.
private struct MainWindowSettingsTransferPresentation: ViewModifier {
	@Bindable var model: MainWindowSettingsTransferModel

	func body(content: Content) -> some View {
		let requestID = model.importRequest.request?.id
		content
			.fileImporter(
				isPresented: PendingFileRequest<Void>.presentation($model.importRequest),
				allowedContentTypes: [.propertyList]
			) { result in
				guard let requestID else { return }
				model.completeImport(result, requestID: requestID)
			}
			.fileExporter(
				// The panel reports its end through its two handlers.
				isPresented: Binding(get: { model.exportedData != nil }, set: { _ in }),
				item: model.exportedData.map(PropertyListExport.init(data:)),
				contentTypes: [.propertyList],
				defaultFilename: SettingsArchive.defaultArchiveFilename,
				onCompletion: model.session.completeExport,
				onCancellation: { model.session.completeExport(.failure(CocoaError(.userCancelled))) }
			)
			.modifier(SettingsTransferPresentation(session: model.session, host: .mainWindow))
			.modifier(SettingsExportOptionsPresentation(
				isPresented: $model.isChoosingExportOptions,
				export: model.export
			))
	}
}

extension View {
	func settingsTransfer(_ model: MainWindowSettingsTransferModel) -> some View {
		modifier(MainWindowSettingsTransferPresentation(model: model))
	}
}
