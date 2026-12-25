// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Observation

/// Pane selection, folder locations, inventory and presentation requests. Theme
/// and font fields read the controller directly rather than keeping a second copy.
@MainActor
@Observable
final class SettingsModel {
	/// Bindings for everything that *is* a setting key.
	let settings = ObservableSettings.shared

	/// The defaults databases themselves, for the one question a binding cannot
	/// answer: what is persisted, as opposed to what a read resolves to.
	@ObservationIgnored
	let stores = SettingsStores.live

	/** The language the application has been told to run in.

	 Read out of what the standard domain has actually persisted rather than
	 through the key: the effective value of `AppleLanguages` also carries the
	 system's own language list, and a Mac set to Hungarian would then show
	 Hungarian here instead of System Default. The discarded read above it is
	 what registers a view reading this property with the observable store, so
	 the picker follows a change made anywhere else. */
	var appLanguage: AppLanguage {
		get {
			_ = settings[SettingsKeys.Internals.appLanguages]
			let key = SettingsKeys.Internals.appLanguages
			let persisted = stores.persistentDomain(for: key.storage)[key.name] as? [String]
			return AppLanguage(override: persisted)
		}
		set {
			settings[stored: SettingsKeys.Internals.appLanguages] = newValue.override
		}
	}

	/// The sidebar's rows, in order, with the panes each one shows.
	var destinations: [SettingsDestination] = []
	var searchText = ""

	var matchingDestinations: [SettingsDestination] {
		destinations.filter { $0.matches(searchText: searchText) }
	}

	/// The row the window is showing, by the pane that names it.
	private(set) var selection = SettingsPane.general

	var currentDestination: SettingsDestination? {
		destinations.first { $0.id == selection }
	}

	@ObservationIgnored let dependencies: SettingsDependencies

	var themeStore: ThemeStore {
		dependencies.themeStore
	}

	var fileTransfers: FileTransferStore {
		dependencies.fileTransfers
	}

	/// The servers the panes list.
	var sessions: [ServerSession] {
		dependencies.chatServices.chatSession?.sessions ?? []
	}

	var transcriptTheme: TranscriptTheme {
		themeStore.theme
	}

	/// `nil` when no folder is configured, which the popup shows as its
	/// "no location selected" title.
	var transcriptFolder: URL?
	var downloadFolder: URL?
	var usesCustomDownloadFolder = false

	var ircv3Connections: [IRCv3ConnectionSummary] = []

	/// Presentation requests consumed by the SwiftUI Settings scene. The file
	/// panel's request lives here rather than in the view, so the action that
	/// raises it and the completion that consumes it read one value.
	var fileRequest = PendingFileRequest<SettingsImportRequest>()
	var exportedThemeData: Data?
	var exportedThemeFilename = ""
	var presentationFailure: SettingsOperationFailure?
	/// The system Fonts panel, while it is choosing the transcript font.
	@ObservationIgnored let fontPanel = TranscriptFontPanel()
	/// The read and import of a chosen theme file, for whoever needs to wait
	/// for its outcome; the view does not.
	@ObservationIgnored var themeImportTask: Task<Void, Never>?
	let readThemeDocument: @Sendable (URL) async throws -> Data

	@ObservationIgnored
	private lazy var notifications = NotificationSubscriptions()
	@ObservationIgnored
	private var notificationsAreActive = false

	init(
		dependencies: SettingsDependencies,
		readThemeDocument: @escaping @Sendable (URL) async throws -> Data = { try await SettingsDocumentReader.read(from: $0) }
	) {
		self.dependencies = dependencies
		self.readThemeDocument = readThemeDocument
		destinations = SettingsDestination.builtIn
	}

	isolated deinit {
		themeImportTask?.cancel()
	}

	// MARK: - Scene lifecycle

	/// Opens the window on the row a caller asked for, or the one it was left
	/// on, and starts following what the panes cannot read from the key store.
	func activate(selection: SettingsSceneSelection) {
		prepareNotifications()
		// A menu request names a destination, including when it names the one
		// already selected. An earlier search must not hide that destination.
		searchText = ""
		destinations = SettingsDestination.builtIn
		refreshAll()
		show(requested(selection))
	}

	func deactivate() {
		dependencies.editing.finishEditing()
		cancelThemeImport()
		fontPanel.release()
		notifications.cancelAll()
		notificationsAreActive = false
		dependencies.reloads.perform([.highlightKeywords, .settingsChanged])
	}

	private func prepareNotifications() {
		guard notificationsAreActive == false else { return }
		notificationsAreActive = true
		notifications.observe(SessionCapabilitiesDidChange.self) { [weak self] _ in
			self?.refreshIRCv3Connections()
		}
		notifications.observe(ChatSessionListWasModified.self) { [weak self] _ in
			self?.refreshIRCv3Connections()
		}
	}

	/// The pane a scene request names, or the one the window was left on.
	private func requested(_ selection: SettingsSceneSelection) -> SettingsPane {
		switch selection {
		case .notifications: .notifications
		case .style: .style
		case .advanced: .advanced
		case .default: remembered ?? .general
		}
	}

	/// Where the window was left, as long as it still names a row.
	private var remembered: SettingsPane? {
		SettingsKeys.Internals.selectedSettingsPane.storedValue
			.flatMap { SettingsDestination.named($0)?.id }
	}

	/** Shows a row and reports where the window ended up, even when that is the
	 row already showing: the first destination it opens on is not a change, but
	 it is still what the window has to remember. */
	private func show(_ requested: SettingsPane) {
		if select(requested) == false {
			selectionChanged(to: selection)
		}
	}

	// MARK: - Selection

	/** Shows the row that draws `pane`, as long as the sidebar is listing it. A
	 pane the sidebar does not list leaves the window where it is. */
	@discardableResult
	func select(_ pane: SettingsPane) -> Bool {
		guard let row = destinations.first(where: { $0.panes.contains(pane) }), row.id != selection else {
			return false
		}
		dependencies.editing.finishEditing()
		selection = row.id
		selectionChanged(to: row.id)
		return true
	}

	private func selectionChanged(to selection: SettingsPane) {
		if let row = SettingsDestination.row(showing: selection) {
			SettingsKeys.Internals.selectedSettingsPane.value = row.storedIdentifier
		}
		// The one pane whose content is read from outside the key store is
		// refreshed as it is opened rather than polled.
		if selection == .ircv3 {
			refreshIRCv3Connections()
		}
	}

	func refreshIRCv3Connections() {
		ircv3Connections = sessions.map { session in
			IRCv3ConnectionSummary(
				id: session.uniqueIdentifier,
				name: session.networkNameAlt.isEmpty ? session.serverAddress ?? "" : session.networkNameAlt,
				isConnected: session.isLoggedIn,
				capabilities: session.enabledCapabilityNames.sorted()
			)
		}
	}

	func refreshAll() {
		refreshFolders()
		refreshIRCv3Connections()
	}

	// MARK: - Failures

	func report(_ error: any Error, from operation: SettingsOperation) {
		report(error.localizedDescription, from: operation)
	}

	/// Names the operation that stopped, so the alert can say what to do about
	/// it rather than only that something in Settings went wrong.
	func report(_ reason: String, from operation: SettingsOperation) {
		presentationFailure = SettingsOperationFailure(operation: operation, reason: reason)
	}
}
