// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

struct MainWindowSelectionChanged: SubjectMessage {
	typealias Subject = MainWindow

	nonisolated static let name = Notification.Name("Glasstual.mainWindowSelectionChanged")

	let subject: MainWindow
}

/** The application's one window.

 The explicit Objective-C name is what AppKit writes into the saved application
 state for the restoration class, so it has to be stable across a launch, not
 across a release: changing it costs the full-screen state and the Space the
 window was on once. The frame is not part of that blob — it is stored under the
 `setFrameAutosaveName` key and survives. */
@MainActor
@objc(GlasstualMainWindow)
final class MainWindow: NSWindow, NSWindowDelegate, NSWindowRestoration, CustomKeyboardEventResponder {
	private(set) var formattingMenu: TextFormattingMenu!
	private(set) var inputContentView: InputFieldContentView!
	private let dependencies: MainWindowDependencies
	let columnModel: MainWindowColumnModel
	let sheetModel = MainWindowSheetModel()
	/// The settings import and export the File menu starts on this window.
	let settingsTransfer: MainWindowSettingsTransferModel
	let chrome = MainWindowChrome()
	private var hostingController: NSHostingController<MainWindowRootView>?

	/// Never lower than the open columns need, whoever sets it: the hosting
	/// view resets the minimum as it lays the columns out.
	override var contentMinSize: NSSize {
		get { super.contentMinSize }
		set {
			super.contentMinSize = NSSize(
				width: max(newValue.width, columnModel.minimumContentWidth),
				height: max(newValue.height, MainWindowConstants.minimumContentSize.height)
			)
		}
	}

	/// The input field is built by its content view so it can use TextKit 2.
	var inputTextField: InputField! {
		inputContentView?.textView
	}

	private(set) var loadingScreen: MainWindowLoadingScreen!
	private(set) var memberList: MemberList!
	private(set) var sidebar: Sidebar!
	var inputHistory: InputHistory!
	/// The text typed into every conversation and not sent.
	private(set) var inputDrafts: InputDrafts!
	/// The offer to upload the long text just pasted.
	let pasteOffer = LongPasteOffer()
	var inputCompletion: InputCompletion!
	/// The views the sidebar items are drawn into. The window owns them; the items
	/// hold only a weak back-reference the registry installs.
	private(set) lazy var transcriptControllers = TranscriptControllerRegistry(
		window: self,
		dependencies: dependencies.transcript,
		commands: .raised(in: self, through: menuController)
	)
	/// The application-wide snapshot ``appearanceStorage`` was built from.
	private var appearanceSnapshot: ResolvedAppearance?
	/// What the window has open. The sidebar shares it.
	let selection = MainWindowSelection()
	let keyEventHandler = KeyEventHandler()
	/** The transcript zoom the View menu last left.

	 Stored beside the column widths rather than held for the session only: the
	 zoom is a reading setting, and it used to be back at 100% on the next
	 launch. Every new transcript view reads it as it loads. */
	var textSizeMultiplier = 1.0 {
		didSet {
			guard textSizeMultiplier != oldValue else { return }
			stateStore.saveTextSizeMultiplier(textSizeMultiplier)
		}
	}

	/// The window's own handle on the state it restores from. One handle: a
	/// store built per call builds a defaults-suite handle with it, and the
	/// zoom above writes on every step of the View menu's Increase Font Size.
	let stateStore = MainWindowStateDefaults()

	private var hasConfigured = false
	private let notifications = NotificationSubscriptions()

	init(
		contentRect: NSRect,
		styleMask style: NSWindow.StyleMask,
		backing bufferingType: NSWindow.BackingStoreType,
		defer flag: Bool,
		dependencies: MainWindowDependencies
	) {
		self.dependencies = dependencies
		columnModel = MainWindowColumnModel(theme: dependencies.transcript.theme)
		settingsTransfer = MainWindowSettingsTransferModel(session: dependencies.settingsTransfer)
		super.init(contentRect: contentRect, styleMask: style, backing: bufferingType, defer: flag)
		prepareInitialState()
	}

	private func prepareInitialState() {
		/* A constant, so it is set once here rather than restated by every
		 title update -- which used to mean on every selection change and every
		 connection-state change. */
		setAccessibilityIdentifier(AccessibilityIdentifier.mainWindow)
		installUIObjects()
		inputDrafts = InputDrafts(window: self, store: dependencies.drafts)
		inputTextField.draftDidChange = { [weak self] in
			guard let self else { return }
			inputDrafts.fieldDidChange()
			pasteOffer.fieldDidChange(inputTextField.string, in: selectedItem)
		}
		connectFileUploads()
		inputHistory = InputHistory(window: self)
		let scriptCommands = { [scripts = dependencies.scripts] in scripts.commandNames }
		inputCompletion = InputCompletion(window: self, scriptCommands: scriptCommands)
		inputTextField.scriptCommands = scriptCommands
		updateAppearance()
	}

	private func installUIObjects() {
		formattingMenu = TextFormattingMenu()
		formattingMenu.attach(to: self)
		inputContentView = InputFieldContentView(frame: .zero)
		loadingScreen = MainWindowLoadingScreen()
		memberList = MemberList(avatars: dependencies.transcript.avatars)
		sidebar = Sidebar(selection: selection, networkIcons: dependencies.networkIcons)
		sidebar.attach(to: self)
		selection.onChange = { [weak self] oldItem, newItem in
			guard let self else { return }
			sidebar.selectionDidMove()
			selectionDidChange(from: oldItem, to: newItem)
		}
		columnModel.attach(to: self)
	}

	/// Installs the native adapters and restores the window's own presentation state.
	func configure() {
		guard hasConfigured == false else {
			return
		}

		hasConfigured = true
		inputContentView.configure()

		delegate = self
		allowsConcurrentViewDrawing = false
		autorecalculatesKeyViewLoop = true
		isRestorable = true
		restorationClass = Self.self
		installWindowChrome()
		installInputFieldMenu()
		updateAppearance()
		reloadLoadingScreen()
		loadWindowState()
		registerKeyHandlers()
	}

	/// The connections the window draws.
	var chatSession: ChatSession {
		dependencies.chatSession
	}

	var menuController: MenuActionController {
		dependencies.menuController
	}

	/// The questions waiting in the window's conversations.
	var promptRegistry: PendingPromptRegistry {
		dependencies.promptRegistry
	}

	/// The files on their way to a server's file host.
	var uploads: FileUploads {
		dependencies.uploads
	}

	var applicationState: (any ApplicationStatePresenting)? {
		dependencies.applicationState
	}

	private func installWindowChrome() {
		/* `.fullSizeContentView` is what lets the sidebar material run the full
		 height of the window, behind the traffic lights. The titlebar itself
		 draws nothing: each column draws what sits behind its part of the
		 toolbar, and the transcript draws an opaque strip in its own background
		 there so messages never show through the window title. `.none` for the
		 separator because a line across the window would cut the sidebar. */
		styleMask.insert(.fullSizeContentView)
		titlebarAppearsTransparent = true
		titlebarSeparatorStyle = .none
		toolbarStyle = .unified
		titleVisibility = .visible
		installSwiftUIContent()
	}
}

// MARK: - Window chrome

private extension MainWindow {
	func installSwiftUIContent() {
		let rootView = MainWindowRootView(
			columns: columnModel,
			sheets: sheetModel,
			settingsTransfer: settingsTransfer,
			chrome: chrome,
			loadingScreen: loadingScreen,
			sidebar: sidebar,
			memberList: memberList,
			inputContentView: inputContentView,
			promptRegistry: promptRegistry,
			scrollback: dependencies.transcript.scrollback,
			uploads: uploads,
			pasteOffer: pasteOffer,
			commands: menuController
		)
		let hostingController = NSHostingController(rootView: rootView)
		/* The window sizes itself. Given the minimum size, SwiftUI widens the
		 window to present the member list instead of narrowing the
		 conversation; the minimum follows the open columns instead. */
		hostingController.sizingOptions = []
		/* A window takes the size of the view it is given. Without one here the
		 window would lay out once at its minimum and again at its real size, and
		 SwiftUI reports glass that moves twice in one frame as a fault. */
		hostingController.view.setFrameSize(contentRect(forFrameRect: frame).size)
		contentViewController = hostingController
		self.hostingController = hostingController
	}
}

// MARK: - Appearance and lifecycle

extension MainWindow {
	func observeNotifications() {
		notifications.observe(ApplicationAppearanceChanged.self) { [weak self] _ in
			self?.updateAppearance()
		}
		notifications.observe(ThemeAppearanceChanged.self) { [weak self] _ in
			self?.reloadTheme()
		}
		notifications.observe(ThemeWasModified.self) { [weak self] _ in
			self?.reloadTheme()
		}
		/* Synchronously, so that a settings sheet's write and the redraw it asks
		 for happen in the same turn. */
		notifications.observeSynchronously(SettingsReloadRequest.self) { [weak self] request in
			self?.settingsChanged(request.action)
		}
	}

	/** Adopts the application's appearance override, if any.

	 Only the window's `NSAppearance` follows here. The transcripts and the
	 conversation background resolve theme colours, and `ThemeStore` announces
	 those through `ThemeAppearanceChanged` and its observed snapshot, so they
	 update in place. */
	private func updateAppearance() {
		let properties = dependencies.appearance.properties
		guard appearanceSnapshot != properties else { return }
		appearanceSnapshot = properties
		appearance = properties.appKitAppearance
	}

	private func loadWindowState() {
		repairRestoredWindowFrame()
		restoreSavedContentSplitViewState()
		textSizeMultiplier = stateStore.loadTextSizeMultiplier()
		sidebar.favoritesExpanded = stateStore.loadFavoritesExpanded()
		sidebar.favoritesExpandedDidChange = { [stateStore] isExpanded in
			stateStore.saveFavoritesExpanded(isExpanded)
		}
	}

	private func repairRestoredWindowFrame() {
		let repairedFrame = MainWindowFrameRestorationPolicy.repairedFrame(
			frame,
			minimumSize: minSize,
			minimumVisibleSize: MainWindowConstants.minimumRestoredVisibleSize,
			visibleScreenFrames: NSScreen.screens.map(\.visibleFrame)
		)
		guard repairedFrame != frame else { return }
		setFrame(repairedFrame, display: false)
		if frameAutosaveName.isEmpty == false {
			saveFrame(usingName: frameAutosaveName)
		}
	}

	func prepareForApplicationTermination() {
		notifications.cancelAll()
		saveContentSplitViewState()
		saveSelection()
		memberList.assign(to: nil)
		delegate = nil
		selection.adopt(nil)
		/* The window stays open. AppKit records a window closed at quit as
		 closed, and the next launch then has nothing to restore. */
	}

	static func restoreWindow(
		withIdentifier _: NSUserInterfaceItemIdentifier,
		state _: NSCoder,
		completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
	) {
		/* AppKit calls the class itself, so the window is found through the
		 application it belongs to. */
		completionHandler((NSApp.delegate as? ApplicationDelegate)?.services.mainWindow, nil)
	}

	/* The selected item is not encoded into the window's restorable state.
	 `MainWindowStateDefaults` already persists it -- written at termination, read
	 by `restoreSelectionDuringSetup()` once the chat session exists. AppKit
	 restores the window itself, meaning
	 its frame, whether it was in full screen, and the Space it was on. That
	 happens between `applicationWillFinishLaunching` and
	 `applicationDidFinishLaunching`, so the application builds this window in
	 the first of the two. Built any later, the window did not exist when the
	 restoration class was asked for it, and nothing was restored. */
}

// MARK: - Settings reload

/** What a setting change makes the main window redo.

 The window builds and holds the two sidebars, the input field and its history,
 so it answers the obligations about them itself. Nothing in the settings
 layer knows they exist; it announces what changed and this is the owner that
 reads the announcement.

 Every step is idempotent and derives its result from the store rather than from
 the change, so an obligation that arrives twice costs a redraw and nothing
 else. */
extension MainWindow {
	func settingsChanged(_ action: SettingsReloadAction) {
		/* Also on the coarse change: the badge counts what the connections hold,
		 and the connections drop the public-message half of them when that
		 setting goes off. */
		if action.isDisjoint(with: [.dockIconBadges, .settingsChanged]) == false {
			reloadDockIconBadge()
		}

		if action.isDisjoint(with: [.memberList, .memberListUserBadges]) == false {
			memberList?.invalidatePresentation()
		}

		if action.contains(.sidebar) {
			/* A changed session list is a different list: the rows are rebuilt at
			 once rather than coalesced with the next inbound burst. */
			sidebar?.rebuildNow()
		} else if action.contains(.sidebarUnreadBadges) {
			sidebar?.setNeedsRefresh()
		}

		if action.contains(.textDirection) {
			inputTextField?.updateTextDirection()
		}

		if action.contains(.textFieldFontSize) {
			inputTextField?.updateTextBasedOnPreferredFontSize()
		}

		if action.contains(.inputHistoryScope) {
			inputHistory?.noteInputHistoryObjectScopeDidChange(
				selectedItemIdentifier: selectedItem?.uniqueIdentifier, sessions: chatSession.sessions
			)
		}

		if action.contains(.inputDrafts) {
			inputDrafts?.settingDidChange()
		}

		/* Both change how a line is laid out. The theme controller has already
		 republished its snapshot by the time this runs, so the transcripts are
		 asked once, here, rather than once per owner. */
		if action.isDisjoint(with: [.style, .textDirection]) == false {
			reloadTheme()
		}
	}

	/// The badge is drawn for the screen the window is on, which is why the dock
	/// tile is the window's to redraw and not the notification layer's.
	private func reloadDockIconBadge() {
		if SettingsKeys.Notifications.displayDockBadge.value {
			DockIcon.resetCachedCount()
			DockIcon.updateDockIcon(for: chatSession)
		} else {
			DockIcon.drawWithoutCount()
		}
	}
}

// MARK: - Window delegate

extension MainWindow {
	/// The dock tile is drawn for the screen the window is on, so a move
	/// between displays redraws it. Nothing else about the window changes.
	private func redrawDockIconForScreenChange() {
		guard applicationState?.applicationIsTerminating != true else { return }
		DockIcon.resetCachedCount()
		DockIcon.updateDockIcon(for: chatSession)
	}

	private func resetSelectedItemState() {
		guard applicationState?.applicationIsTerminating != true else { return }
		if let selectedItem {
			selectedItem.resetState()
			noteItemWasViewed(selectedItem)
		}
		DockIcon.updateDockIcon(for: chatSession)
	}

	func noteItemWasViewed(_ item: ChatItem) {
		guard isKeyWindow, let conversation = item.associatedConversation else { return }
		conversation.associatedSession?.readMarkers.markConversation(asRead: conversation)
	}

	func windowDidChangeScreen(_: Notification) {
		redrawDockIconForScreenChange()
	}

	func windowDidBecomeKey(_: Notification) {
		resetSelectedItemState()
	}

	func window(_: NSWindow, shouldPopUpDocumentPathMenu _: NSMenu) -> Bool {
		false
	}

	func window(
		_: NSWindow,
		shouldDragDocumentWith _: NSEvent,
		from _: NSPoint,
		with _: NSPasteboard
	) -> Bool {
		false
	}

	/// A password half typed into a question's secure field does not stay
	/// behind a window the reader left.
	func windowDidResignKey(_: Notification) {
		promptRegistry.discardTypedSecrets()
	}

	func windowDidResize(_: Notification) {
		inputTextField.recalculateTextViewSize()
	}

	func windowShouldZoom(_: NSWindow, toFrame _: NSRect) -> Bool {
		styleMask.contains(.fullScreen) == false
	}
}

// MARK: - Formatting menu

private extension MainWindow {
	/** The formatter submenu joins the input field's own context menu here,
	 once, and not from `windowWillReturnFieldEditor`: answering that hands the
	 input field to every control in the window as its field editor, and the
	 sidebar's search field then edits through the chat input.

	 A text view starts with a menu every text view shares, so the submenu goes
	 into a copy. */
	func installInputFieldMenu() {
		let editorMenu = inputTextField.menu?.copy() as? NSMenu ?? NSMenu()
		let formatterMenu = formattingMenu.formatterMenu
		if editorMenu.indexOfItem(withTitle: formatterMenu.title) < 0 {
			editorMenu.addItem(.separator())
			editorMenu.addItem(formatterMenu)
		}
		inputTextField.menu = editorMenu
	}
}
