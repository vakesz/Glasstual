// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** Builds and owns the long-lived objects of the running application.

 The application delegate makes one before AppKit finishes launching, which is
 before the default settings are registered. So everything that reads the
 settings, the keychain or the disk is lazy, and is made when the launch or a
 command first needs it.

 Only `Application` names this type. A feature is handed the objects it uses
 through its initializer. What an object made here needs later, such as the main
 window, it reads through a closure that borrows this one. */
@MainActor
final class AppServices {
	// MARK: - What the application is showing

	/// The connections. The delegate makes them once the settings are readable.
	var chatSession: ChatSession?
	/// The delegate owns the window; the menu controller belongs to the
	/// application object.
	weak var mainWindow: MainWindow?
	weak var menuController: MenuActionController?
	/// How far the launch or the shutdown has got.
	weak var applicationState: (any ApplicationStatePresenting)?

	// MARK: - Settings and appearance

	/// The appearance is the process's, as `NSApp` has one: only one of these
	/// may resolve it.
	lazy var appearance = Appearance()
	private(set) lazy var theme = ThemeStore(stores: .live, appearance: appearance)
	/// What every transcript renders a printed line against, kept so a line does
	/// not read the defaults store.
	private(set) lazy var transcriptSettings = TranscriptSettingsStore()
	let settingsEditing = SettingsEditingSession()
	private(set) lazy var settingsReloads = SettingsReloadPerformer(
		transcriptSettings: transcriptSettings,
		appearance: appearance,
		theme: theme,
		mentions: { [unowned self] in mentions },
		chatSession: { [weak self] in self?.chatSession }
	)
	private(set) lazy var settingsTransfer = SettingsTransferSession(
		sessionSource: .application(SettingsTransferApplication(
			chatSession: { [weak self] in self?.chatSession },
			isTerminating: { [weak self] in self?.isTerminating == true },
			reload: { [weak self] in self?.settingsReloads.perform(forKeys: $0) }
		)),
		editing: settingsEditing
	)

	// MARK: - Questions and alerts

	/// Every question waiting for an answer, and the one place questions are
	/// asked, as alerts or in the conversation.
	let promptRegistry: PendingPromptRegistry
	let prompts: PromptRouter
	private(set) lazy var fileLogAlerts = FileLogAlerts(prompts: prompts)

	// MARK: - The chat layer

	/// The lines stored for every conversation. One database file has one owner.
	lazy var scrollback = Scrollback(location: .standard)
	/// The messages that mentioned the reader, on every server.
	private(set) lazy var mentions = Mentions(store: MentionStore(
		fileURL: ApplicationPaths.groupContainerApplicationSupportURL?
			.appendingPathComponent("Mentions.plist", isDirectory: false)
	))
	private(set) lazy var chatServices = makeChatServices()
	private(set) lazy var connectionRequests = ServerConnectionRequests(services: chatServices)
	/// Made here because the scenes ask for the store that lists these before
	/// the chat services may be made.
	private let fileTransferRegistry = DCCFileTransferRegistry()
	private(set) lazy var fileTransfers = FileTransferStore(registry: fileTransferRegistry, scenes: scenes)
	private(set) lazy var messageRules = MessageRules()
	private(set) lazy var scripts = ScriptCatalogStore()
	lazy var drafts = DraftStore(
		fileURL: ApplicationPaths.groupContainerApplicationSupportURL?
			.appendingPathComponent("Drafts.plist", isDirectory: false)
	)
	private(set) lazy var uploads = FileUploads(dependencies: FileUploadDependencies(
		conversation: { [weak self] in self?.chatSession?.findItem(withId: $0) as? Conversation },
		ask: { [weak self] in self?.mainWindow?.askToUpload($0) },
		closeQuestion: { [weak self] in self?.mainWindow?.closeUploadQuestion($0) },
		addLink: { [weak self] in self?.mainWindow?.addUploadedLink($0, to: $1, replacing: $2) }
	))
	private(set) lazy var notifications = UserNotificationController(dependencies: UserNotificationDependencies(
		chatSession: { [weak self] in self?.chatSession },
		mainWindow: { [weak self] in self?.mainWindow },
		fileTransfers: { [unowned self] in fileTransfers },
		showNotificationSettings: { [weak self] in self?.scenes.openSettings(.notifications) },
		presentAlert: { [prompts] in await prompts.ask($0, on: .mainWindow).response }
	))

	/// The settings a session branches on as they are now, against the
	/// application's services.
	var chatEnvironment: ChatEnvironment {
		ChatEnvironment(settings: .current(), services: chatServices)
	}

	// MARK: - Windows

	let scenes = ApplicationScenes()
	/// The edits quitting waits for before it tears anything down.
	let settingsSaves = ServerConfigSaveQueue()

	/** What each windowed feature has open. The scene bridge above installs and
	 opens the windows; these own what is inside them. */
	private(set) lazy var serverChannelLists = ServerChannelListWindowSessions(scenes: scenes, restore: findSession)
	private(set) lazy var addressBooks = AddressBookWindowSessions(scenes: scenes, restore: findSession)
	private(set) lazy var mentionsWindow = MentionsWindow(
		model: MentionsModel(dependencies: MentionsDependencies(
			mentions: mentions,
			servers: { [weak self] in
				(self?.chatSession?.sessions ?? []).map { MentionServer(id: $0.uniqueIdentifier, name: $0.networkNameAlt) }
			},
			conversationExists: { [weak self] in MentionReveal.conversation(of: $0, in: self?.chatSession) != nil },
			reveal: { [weak self] in await MentionReveal.show($0, of: self?.chatSession, in: self?.mainWindow) }
		)),
		scenes: scenes
	)
	private(set) lazy var commandPalette = CommandPaletteWindow(scenes: scenes, makeModel: { [unowned self] in
		CommandPaletteModel(sources: commandPaletteSources)
	})
	private(set) lazy var channelMaskList = ChannelMaskListWindow(scenes: scenes)
	private(set) lazy var transcriptLogViewer = TranscriptLogViewerWindow(scenes: scenes)
	private(set) lazy var scrollbackSearch = ScrollbackSearchWindow(
		model: ScrollbackSearchModel(
			search: { [unowned self] in await scrollback.search($0) },
			targets: { [weak self] in ScrollbackSearchTargets.current(of: self?.chatSession, in: self?.mainWindow) },
			reveal: { [weak self] in
				await ScrollbackSearchReveal.show($0, of: self?.chatSession, in: self?.mainWindow)
			}
		),
		scenes: scenes
	)
	private(set) lazy var serverProperties = ServerPropertiesWindows(
		scenes: scenes,
		dependencies: { [unowned self] in
			ServerPropertiesDependencies(
				prompts: prompts,
				credentials: chatServices.credentialPersistence,
				saves: settingsSaves,
				approvals: chatServices.serverApprovals
			)
		},
		restore: findSession,
		save: configurationEditor.save(server:to:)
	)
	/// What the connection code addresses when one of the windows above, or a
	/// sheet of the main window, is about the connection it is reporting on.
	private(set) lazy var sessionWindows = SessionWindowPresenter(
		mainWindowSheets: { [weak self] in self?.mainWindow?.sheetModel },
		maskList: channelMaskList,
		addressBooks: addressBooks,
		serverProperties: serverProperties,
		applicationIsTerminating: { [weak self] in self?.isTerminating == true }
	)

	// MARK: - Commands and links

	/// What the property windows, the sheets and the commands below save through.
	private(set) lazy var configurationEditor = ConfigurationEditor(
		chatSession: { [weak self] in self?.chatSession },
		display: { [weak self] in self?.mainWindow }
	)
	/// `/serverconfig`, `/channelconfig` and `/setcolor` with a colour.
	private(set) lazy var configurationCommands = ConfigurationCommands(editor: configurationEditor)
	private(set) lazy var linkHandler = ApplicationLinkHandler(
		prompts: prompts,
		sessions: { [weak self] in self?.chatSession?.sessions ?? [] },
		isTerminating: { [weak self] in self?.isTerminating == true },
		connect: connectionRequests.connect(using:),
		perform: ApplicationLinkHandler.performer(
			menu: { [weak self] in self?.menuController },
			scripts: scripts,
			connectionRequests: connectionRequests
		)
	)

	/// What Shortcuts, Siri, Spotlight and Focus may ask of the chat session, and
	/// the index that tells Spotlight about its conversations.
	private(set) lazy var intentActions: any IntentActions = ChatSessionIntentActions(
		chatSession: { [weak self] in self?.chatSession },
		openLink: { [weak self] in self?.linkHandler.open($0) }
	)
	private(set) lazy var conversationIndex = ConversationIndexCoordinator(actions: intentActions)

	/// Redraws a conversation when its timed mute is over.
	private(set) lazy var muteExpiry = ConversationMuteExpiry(
		sessions: { [weak self] in
			guard let self, isTerminating == false else { return [] }
			return chatSession?.sessions ?? []
		},
		redraw: { [weak self] in
			self?.mainWindow?.sidebarNeedsRefresh()
			DockIcon.updateDockIcon(for: self?.chatSession)
		}
	)

	// MARK: - Images

	private lazy var inlineImageLoader = InlineImageLoader(budget: InlineImageBudget())
	private let highlightExpressions = TranscriptHighlightExpressions()
	/// The icons networks advertise, shared by every server row.
	private lazy var networkIcons = RemoteImageStore(configuration: .networkIcons)
	/// The profile pictures people set on the server, shared by member rows and
	/// transcript headers.
	private lazy var avatars: RemoteImageStore = {
		let store = RemoteImageStore(configuration: .avatars)
		store.releaseOwner(on: SessionProfilesDidChange.self) { $0.isReset ? $0.subject.uniqueIdentifier : nil }
		return store
	}()

	init() {
		promptRegistry = PendingPromptRegistry()
		prompts = PromptRouter(registry: promptRegistry)
	}

	/// The window for a menu command. The launch makes it before AppKit can send
	/// one, so there is no command to run without it.
	var requiredMainWindow: MainWindow {
		guard let mainWindow else {
			preconditionFailure("A menu command ran before the main window was made")
		}
		return mainWindow
	}

	private var isTerminating: Bool {
		applicationState?.applicationIsTerminating == true
	}

	/// Finds the connection a restored window belongs to.
	private var findSession: @MainActor (String) -> ServerSession? {
		{ [weak self] in self?.chatSession?.findSession(withId: $0) }
	}
}

// MARK: - Composition

extension AppServices {
	/** Hands the chat layer the window, the menus and `delegate`, and makes the
	 window, the menus and the Spotlight index observe the chat session. The
	 connection code reaches the application only through what is set here.

	 Called once, after the window exists and before the saved connections are
	 restored, so that the observers see their rows appear. */
	func connect(to delegate: ApplicationDelegate) {
		applicationState = delegate
		mainWindow = delegate.mainWindow
		connectChatServices()
		connectPrompts()

		/* Every branch the connection code takes on a setting reads its snapshot,
		 so it is refreshed before anything else reacts to the write. */
		ObservableSettings.shared.performReload = { [weak self] action in
			self?.chatSession?.refreshEnvironmentSettings()
			self?.settingsReloads.perform(action)
		}

		if let mainWindow {
			chatSession?.addObserver(mainWindow)
		}
		if let menuController {
			chatSession?.addObserver(menuController)
		}
		chatSession?.addObserver(conversationIndex)
		chatSession?.addObserver(muteExpiry)
		chatSession?.addObserver(uploads)
		uploads.removeLeftovers()
		conversationIndex.schedule()
	}

	private func connectChatServices() {
		let services = chatServices
		services.output = mainWindow
		services.sessionWindows = sessionWindows
		services.prompts = prompts
		services.configurationCommands = configurationCommands
		services.menu = menuController
		services.channelList = serverChannelLists
		services.applicationState = applicationState
		services.notifications = notifications
		services.fileTransfers.presenter = fileTransfers
		services.messageRules = messageRules.engine
		services.mentions = mentions
		mentions.start()
		services.runScript = { [scripts] command, input, target, session in
			scripts.runScript(forOutgoingCommand: command, input: input, target: target, on: session)
		}
		services.chatSession = chatSession
		services.themeNicknameFormat = { [theme] in theme.theme.nicknameFormat }
		services.updateDockBadge = { [weak self] in DockIcon.updateDockIcon(for: self?.chatSession) }
		services.openAccountWindow = { [weak self] session, window in self?.open(window, for: session) }
		services.conversationMuteDidChange = { [weak self] in self?.muteExpiry.muteDidChange() }
	}

	private func open(_ window: AccountWindow, for session: ServerSession) {
		switch window {
		case .signIn:
			serverProperties.open(for: session, at: .identity)
		case .registration:
			guard let mainWindow else { return }
			/* The registration opens on the selected connection. */
			mainWindow.select(session)
			ApplicationForeground.bringForward(mainWindow)
			MenuSheetPresenter(services: self).presentAccountRegistration(for: session)
		}
	}

	/// Tells the prompt router where a question can appear in the window and
	/// which connection each session is on.
	private func connectPrompts() {
		prompts.resolveAnchor = { [weak self] scope in
			self?.mainWindow?.promptAnchor(for: scope)
		}
		prompts.revealWindow = { [weak self] in
			guard let window = self?.mainWindow, window.isVisible == false else { return }
			ApplicationForeground.bringForward(window)
		}
		prompts.announce = { [weak self] prompt in
			self?.mainWindow?.announcePrompt(prompt)
		}
		promptRegistry.isConnectionCurrent = { [weak self] scope in
			guard let connection = scope.connection else { return true }
			guard let sessionID = scope.sessionID,
			      let session = self?.chatSession?.findSession(withId: sessionID)
			else { return false }
			return session.promptConnection == connection
		}
	}

	private func makeChatServices() -> ChatServices {
		ChatServices(
			certificates: CertificatePresenter(prompts: prompts),
			connectToServer: { [weak self] in self?.connectionRequests.connect(using: $0) },
			fileTransfers: fileTransferRegistry,
			credentialPersistence: KeychainPersistence(reportFailure: { [prompts] error, retry in
				KeychainAlerts.showFailure(
					error,
					about: PromptScope(origin: .application, revealsMainWindow: false),
					through: prompts,
					retry: retry
				)
			}),
			scrollback: scrollback,
			fileLogs: FileLogCommands(reportFailure: { [weak self] in self?.fileLogAlerts.report($0) }),
			stsPolicies: STSPolicyStore(stores: .live),
			serverApprovals: ServerApprovalStore(stores: .live),
			dccPeerCertificates: DCCPeerCertificateStore(
				fileURL: ApplicationPaths.groupContainerApplicationSupportURL?
					.appendingPathComponent("DCC Peer Certificates.plist", isDirectory: false)
			)
		)
	}

	/// What the main window is made with, once there is a chat session to draw.
	func mainWindowDependencies(
		drawing chatSession: ChatSession,
		commands menuController: MenuActionController
	) -> MainWindowDependencies {
		MainWindowDependencies(
			chatSession: chatSession,
			menuController: menuController,
			promptRegistry: promptRegistry,
			appearance: appearance,
			scripts: scripts,
			drafts: drafts,
			uploads: uploads,
			settingsTransfer: settingsTransfer,
			networkIcons: networkIcons,
			transcript: transcriptDependencies,
			applicationState: applicationState
		)
	}

	var transcriptDependencies: TranscriptDependencies {
		TranscriptDependencies(
			theme: theme,
			settings: transcriptSettings,
			inlineImageLoader: inlineImageLoader,
			highlightExpressions: highlightExpressions,
			scrollback: scrollback,
			avatars: avatars,
			prompts: prompts,
			applicationState: applicationState
		)
	}

	func makeSettingsModel() -> SettingsModel {
		SettingsModel(dependencies: SettingsDependencies(
			themeStore: theme,
			fileTransfers: fileTransfers,
			messageRules: messageRules,
			transfer: settingsTransfer,
			editing: settingsEditing,
			reloads: settingsReloads,
			fileLogAlerts: fileLogAlerts,
			chatServices: chatServices
		))
	}

	func makeOnboardingModel() -> OnboardingModel {
		OnboardingModel(dependencies: OnboardingDependencies(
			theme: theme,
			settingsReloads: settingsReloads,
			chatSession: { [weak self] in self?.chatSession },
			mainWindow: { [weak self] in self?.mainWindow }
		))
	}
}
