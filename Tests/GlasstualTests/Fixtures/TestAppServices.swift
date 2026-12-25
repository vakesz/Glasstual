// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual

/** The application's services as a test needs them.

 The tests run inside the application, so one set exists already: `host`. A test
 that changes what a set is showing, such as its chat session, makes a set of
 its own instead, so that nothing has to be put back. */
@MainActor
enum TestAppServices {
	/// The services of the application the tests run in.
	static var host: AppServices {
		guard let delegate = NSApp.delegate as? ApplicationDelegate else {
			preconditionFailure("The tests run inside the application")
		}
		return delegate.services
	}

	/** Services of the test's own, showing what the host shows until the test
	 says otherwise. They share what the process has one of: the resolved
	 appearance and the history database. */
	static func make(showing chatSession: ChatSession? = nil) -> AppServices {
		let host = host
		let services = AppServices()
		services.appearance = host.appearance
		services.scrollback = host.scrollback
		services.applicationState = host.applicationState
		services.chatSession = chatSession ?? host.chatSession
		services.mainWindow = host.mainWindow
		services.menuController = host.menuController
		return services
	}

	/// A theme store over the live settings, apart from the one on screen.
	static func makeTheme() -> ThemeStore {
		let theme = ThemeStore(stores: .live, appearance: host.appearance)
		theme.reload()
		return theme
	}
}

// MARK: - Objects made with the host's services

/* What a suite is not about comes from the host, so a test names only what it
 varies. */

extension MainWindow {
	/// A window drawing the chat session of `services`, or the host's.
	convenience init(
		contentRect: NSRect,
		styleMask: NSWindow.StyleMask,
		backing: NSWindow.BackingStoreType,
		defer flag: Bool,
		services: AppServices? = nil
	) {
		let services = services ?? TestAppServices.host
		guard let chatSession = services.chatSession, let menuController = services.menuController else {
			preconditionFailure("The host has finished launching before a test runs")
		}
		self.init(
			contentRect: contentRect,
			styleMask: styleMask,
			backing: backing,
			defer: flag,
			dependencies: services.mainWindowDependencies(drawing: chatSession, commands: menuController)
		)
	}
}

extension TranscriptController {
	/// A controller with a settings snapshot of its own unless it is given one.
	convenience init(
		item: ChatItem,
		in window: MainWindow,
		inlineImageLoader: InlineImageLoader? = nil,
		settings: TranscriptSettingsStore? = nil,
		scrollback: Scrollback? = nil,
		commands: TranscriptCommandSink? = nil,
		historySource: TranscriptHistorySource? = nil
	) {
		let host = TestAppServices.host.transcriptDependencies
		self.init(
			item: item,
			in: window,
			dependencies: TranscriptDependencies(
				theme: host.theme,
				settings: settings ?? TranscriptSettingsStore(),
				inlineImageLoader: inlineImageLoader ?? host.inlineImageLoader,
				highlightExpressions: host.highlightExpressions,
				scrollback: scrollback ?? host.scrollback,
				avatars: host.avatars,
				prompts: host.prompts,
				applicationState: host.applicationState
			),
			commands: commands ?? .raised(in: window, through: window.menuController),
			historySource: historySource
		)
	}
}

extension MenuActionController {
	override convenience init() {
		self.init(services: TestAppServices.host)
	}
}

extension ChatSession {
	convenience init() {
		self.init(environment: TestAppServices.host.chatEnvironment)
	}
}

extension ServerSession {
	convenience init(config: ServerConfig) {
		self.init(config: config, environment: TestAppServices.host.chatEnvironment)
	}
}

extension MemberList {
	convenience init() {
		self.init(avatars: TestAppServices.host.transcriptDependencies.avatars)
	}
}

extension Sidebar {
	/// A sidebar with no network icons to draw.
	convenience init() {
		self.init(networkIcons: RemoteImageStore(configuration: .networkIcons))
	}
}

extension InlineImageLoader {
	convenience init() {
		self.init(budget: InlineImageBudget())
	}
}

extension ThemeStore {
	convenience init(stores: SettingsStores) {
		self.init(stores: stores, appearance: TestAppServices.host.appearance)
	}
}

extension HighlightLogWindow {
	/// A log whose highlights are revealed nowhere.
	convenience init(session: ServerSession) {
		self.init(session: session) { _ in false }
	}
}

extension ServerPropertiesDependencies {
	static var host: Self {
		let services = TestAppServices.host
		return Self(
			prompts: services.prompts,
			credentials: services.chatServices.credentialPersistence,
			saves: services.settingsSaves,
			approvals: services.chatServices.serverApprovals
		)
	}
}

extension ServerPropertiesEditor {
	convenience init(session: ServerSession?, onSave: @escaping @MainActor (ServerConfig, ServerSession?) -> Void) {
		self.init(session: session, dependencies: .host, onSave: onSave)
	}
}

extension SettingsModel {
	/// Settings over `themeStore`, with a transfer store and edits of its own.
	convenience init(
		themeStore: ThemeStore = TestAppServices.makeTheme(),
		readThemeDocument: @escaping @Sendable (URL) async throws -> Data = { try await SettingsDocumentReader.read(from: $0) }
	) {
		let services = TestAppServices.host
		self.init(
			dependencies: SettingsDependencies(
				themeStore: themeStore,
				fileTransfers: FileTransferStore(registry: DCCFileTransferRegistry()),
				messageRules: services.messageRules,
				transfer: services.settingsTransfer,
				editing: SettingsEditingSession(),
				reloads: services.settingsReloads,
				fileLogAlerts: services.fileLogAlerts,
				chatServices: services.chatServices
			),
			readThemeDocument: readThemeDocument
		)
	}
}
