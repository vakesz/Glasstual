// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import CoreSpotlight
import Network
import os

/// AppKit ships `NSWorkspace.WillSleepMessage` but no power-off equivalent, so
/// the interop shape is spelled out here: the notification to bridge from, and
/// how to make the message. Declaring it as a `MainActorMessage` is what makes
/// Foundation deliver the power-off warning synchronously *on* the main actor
/// instead of handing a nonisolated block to a caller who has to assume.
private struct WorkspaceWillPowerOffMessage: NotificationCenter.MainActorMessage {
	typealias Subject = NSWorkspace

	static var name: Notification.Name {
		NSWorkspace.willPowerOffNotification
	}

	static func makeMessage(_: Notification) -> Self? {
		Self()
	}
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "ApplicationDelegate"
	)
	/// The name the main window's frame is saved under; saved frames depend on it.
	private static let mainWindowFrameName = "Main Window"

	private var hasInstalledMainWindow = false

	private(set) var ghostModeIsOn = false
	private(set) var applicationIsLaunched = false

	/// The shutdown sequence and every piece of state only it reads.
	private(set) lazy var termination = ApplicationTermination(delegate: self)

	/// Shutdown has begun; accepted Settings saves finish before teardown.
	var applicationIsTerminating: Bool {
		termination.isTerminating
	}

	private var reachabilityTask: Task<Void, Never>?
	/// Kept across monitor restarts so a change during sleep is reported on wake.
	private var reachability = NetworkReachability()

	let notifications = NotificationSubscriptions()

	/// The long-lived objects of the application, which this delegate owns.
	let services: AppServices
	private let registerSettings: @MainActor () -> Void
	private let startFolderAccess: @MainActor () -> Bool

	/// IUO preserves the established launch-time contract while allowing nil in tests.
	private(set) var mainWindow: MainWindow!

	private var menuController: MenuActionController? {
		services.menuController
	}

	/// Set together with the main window, which is made with it.
	var chatSession: ChatSession! {
		services.chatSession
	}

	private var idleMonitor: IdleMonitor?

	// MARK: - Initialization

	/// `registerSettings` and `startFolderAccess` are the first two steps of
	/// building the window, in that order: everything after them may read a
	/// setting or write a transcript file.
	init(
		services: AppServices = AppServices(),
		registerSettings: @escaping @MainActor () -> Void = SettingsRegistration.registerDefaults,
		startFolderAccess: @escaping @MainActor () -> Bool = TranscriptFolderAccess.start
	) {
		self.services = services
		self.registerSettings = registerSettings
		self.startFolderAccess = startFolderAccess
		super.init()

		services.applicationState = self
		prepareInitialState()
	}

	private func prepareInitialState() {
		#if DEBUG
			ghostModeIsOn = true // Do not use auto connect during debug
		#else
			let keyboardKeys = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
			if keyboardKeys.contains(.shift) {
				ghostModeIsOn = true
				Self.logger.info("Launching without auto connecting to the configured servers")
			}
		#endif
	}

	/// Makes the settings readable and the transcript folder writable. Nothing
	/// that reads either may be made before this returns.
	func prepareSettings() {
		registerSettings()
		if startFolderAccess() == false {
			services.fileLogAlerts.report(.folderUnavailable)
		}
	}

	/** Builds the main window after the programmatic application and menu graph.

	 It has to exist before `applicationDidFinishLaunching`, because AppKit
	 restores windows before that call. A restoration class with no window to
	 hand back restores neither the frame, full screen nor the Space. */
	private func installMainWindow() {
		guard hasInstalledMainWindow == false, let menuController else {
			return
		}

		hasInstalledMainWindow = true

		prepareSettings()

		let chatSession = ChatSession(environment: services.chatEnvironment)
		services.chatSession = chatSession
		let window = MainWindow(
			contentRect: NSRect(origin: .zero, size: MainWindowConstants.defaultWindowSize),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false,
			dependencies: services.mainWindowDependencies(drawing: chatSession, commands: menuController)
		)
		window.title = ApplicationInfo.applicationName()
		window.identifier = NSUserInterfaceItemIdentifier("GlasstualMainWindow")
		window.contentMinSize = MainWindowConstants.minimumContentSize
		window.tabbingMode = .disallowed
		window.collectionBehavior.insert(.fullScreenPrimary)
		window.isReleasedWhenClosed = false
		window.setAccessibilityLabel(AccessibilityStrings.mainWindow)
		mainWindow = window
		services.mainWindow = window
		SheetPresentation.install(window)
		window.configure()
		/* A first launch opens at the default size, centred; afterwards the
		 saved frame wins. After `configure()`, because installing the content
		 view controller sizes the window to its content, which is the
		 window's minimum. The saved frame is in the container's own defaults,
		 which a test launch shares with the person's launches, so a test
		 launch neither reads nor saves it and always opens as a first launch. */
		let savesFrame = ApplicationForeground.mode.restoresWindows
		if savesFrame == false || window.setFrameUsingName(Self.mainWindowFrameName) == false {
			window.setFrame(window.defaultWindowFrame, display: false)
			window.center()
		}
		if savesFrame {
			window.setFrameAutosaveName(Self.mainWindowFrameName)
		}
		services.theme.reload()
		menuController.prepareInitialState()
		// The observers go in before the sessions that publish their rows are restored.
		services.connect(to: self)
		chatSession.setupConfiguration()
		window.restoreSessionSelection()
		DockIcon.drawWithoutCount()
		window.observeNotifications()
		startApplicationServices()
	}

	private func startApplicationServices() {
		SystemSleepState.beginObserving()

		startWatchingNetworkPath()

		services.muteExpiry.start()

		let idleMonitor = IdleMonitor(chatSession: { [weak self] in self?.chatSession })
		idleMonitor.start()
		self.idleMonitor = idleMonitor
		if let chatSession {
			Task { await GlasstualFocusFilter.restoreActiveFilter(in: chatSession) }
		}

		let workspaceCenter = NSWorkspace.shared.notificationCenter
		notifications.observe(NSWorkspace.didWakeNotification, center: workspaceCenter) { [weak self] notification in
			self?.computerDidWakeUp(notification)
		}
		notifications.observeSynchronously(NSWorkspace.WillSleepMessage.self, center: workspaceCenter) { [weak self] in
			self?.computerWillSleep()
		}
		notifications
			.observeSynchronously(WorkspaceWillPowerOffMessage.self, center: workspaceCenter) { [weak self] in
				self?.computerWillPowerOff()
			}
		notifications
			.observe(NSWorkspace.screensDidWakeNotification, center: workspaceCenter) { [weak self] notification in
				self?.computerScreenDidWake(notification)
			}
		notifications
			.observe(NSWorkspace.screensDidSleepNotification, center: workspaceCenter) { [weak self] notification in
				self?.computerScreenWillSleep(notification)
			}
		NSAppleEventManager.shared().setEventHandler(
			self,
			andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
			forEventClass: AEEventClass(kInternetEventClass),
			andEventID: AEEventID(kAEGetURL)
		)

		/* The mask has to be set before anything creates the shared panel, which
		 is the only reason a colour-picker detail is settled at launch. The
		 panel itself is not touched here: reading `NSColorPanel.shared` builds
		 the whole system picker, whose colour wheel loads Metal and its shader
		 caches for a picker most sessions never open. Each presenter configures the panel it shows —
		 the formatting menu turns alpha off, a SwiftUI `ColorPicker` sets it
		 from `supportsOpacity`. */
		NSColorPanel.setPickerMask([
			.rgbModeMask,
			.grayModeMask,
			.colorListModeMask,
			.wheelModeMask,
			.crayonModeMask,
		])

		// The script scan reads directories, so it runs off the main actor and
		// lands whenever it lands; nothing at launch waits for it.
		services.scripts.refreshCommands()
		completeApplicationLaunch()
	}

	// MARK: - Network reachability

	/** Watches the default network path and tells the sessions when it comes and
	 goes. `ChatSession` lives on the main actor, so the loop does too: no
	 lock, no queue hop, no opting out of the checker. */
	private func startWatchingNetworkPath() {
		/* A path monitor is single use: once cancelled it never delivers another
		 update. Create a fresh one for every start. */
		reachabilityTask?.cancel()

		reachabilityTask = Task { @MainActor [weak self] in
			for await path in NWPathMonitor() {
				guard let self else { return }

				if let reachable = reachability.update(isReachable: path.status == .satisfied) {
					chatSession?.noteReachabilityChanged(reachable)
				}
			}
		}
	}

	func stopWatchingNetworkPath() {
		reachabilityTask?.cancel()
		reachabilityTask = nil
	}

	// MARK: - NSApplication Delegate

	func applicationWillFinishLaunching(_: Notification) {
		/* Before anything else: the policy decides whether the activation the
		 launch asked for happens at all. */
		ApplicationForeground.prepareForLaunch(NSApp)

		services.scenes.install(in: NSApp, services: services)

		/* UserNotifications.framework wants delegation set before app has
		 finished launching. Making the controller sets it. */
		_ = services.notifications

		installMainWindow()
	}

	func applicationDidFinishLaunching(_: Notification) {
		/* The test host lays the main window out without showing it, and
		 shows no welcome flow over it. */
		guard ApplicationForeground.mode.takesForeground else { return }

		mainWindow.makeMain()
		ApplicationForeground.raise(mainWindow)
		presentOnboardingIfNeeded()
	}

	private func completeApplicationLaunch() {
		applicationIsLaunched = true

		if mainWindow.reloadLoadingScreen() {
			chatSession.autoConnect(afterWakeup: false)
		}
	}

	/** First launch: no session has been configured and the setup flow has not
	 been completed or skipped before. The flow is shown on top of the main
	 window's "add a server" placeholder. */
	private func presentOnboardingIfNeeded() {
		guard OnboardingModel.shouldPresentOnLaunch(sessionCount: chatSession.sessions.count) else {
			return
		}

		services.scenes.open(ApplicationSceneID.onboarding)
	}

	/* The delegate stays attached until the process exits. The callbacks below
	 can therefore arrive during termination, and they must not start work that
	 teardown is already undoing. */

	func applicationDidBecomeActive(_: Notification) {
		guard applicationIsTerminating == false else { return }
		services.scripts.refreshCommands()
	}

	func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
		if applicationIsTerminating {
			return false
		}
		guard hasVisibleWindows == false else {
			return true
		}

		ApplicationForeground.raise(mainWindow)
		return true
	}

	/// A Spotlight result for an indexed conversation or server arrives here.
	func application(
		_: NSApplication,
		continue userActivity: NSUserActivity,
		restorationHandler _: @escaping ([any NSUserActivityRestoring]) -> Void
	) -> Bool {
		guard userActivity.activityType == CSSearchableItemActionType,
		      let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String
		else { return false }

		services.linkHandler.openIndexedItem(identifier: identifier)
		return true
	}

	/// Scripts the user opened from the Finder arrive here.
	func application(_: NSApplication, open urls: [URL]) {
		guard applicationIsTerminating == false else { return }
		ScriptInstallGuide(scripts: services.scripts, prompts: services.prompts).open(urls)
	}

	func applicationDockMenu(_: NSApplication) -> NSMenu? {
		menuController?.dockMenu
	}

	func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
		/* The main window encodes its selection with secure coding. */
		true
	}

	// MARK: - URL Events

	/// Registered with `NSAppleEventManager`, which reaches it by selector.
	@objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent _: NSAppleEventDescriptor) {
		guard let stringValue = event.atIndex(1)?.stringValue else {
			return
		}

		services.linkHandler.open(stringValue)
	}

	// MARK: - NSWorkspace Notifications

	private func computerScreenWillSleep(_: Notification) {
		Self.logger.log("Preparing for screen sleep")
		chatSession.prepareForScreenSleep()
	}

	private func computerScreenDidWake(_: Notification) {
		Self.logger.log("Waking from screen sleep")
		chatSession.wakeFromScreenSleep()
	}

	private func computerWillSleep() {
		Self.logger.log("Preparing for sleep")

		chatSession.prepareForSleep()

		stopWatchingNetworkPath()
	}

	private func computerDidWakeUp(_: Notification) {
		Self.logger.log("Waking from sleep")

		startWatchingNetworkPath()

		chatSession.autoConnect(afterWakeup: true)
	}

	private func computerWillPowerOff() {
		terminateGracefully()
	}
}
