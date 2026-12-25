// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("Main window")
@MainActor
struct MainWindowTests {
	/// The window without `configure()`, which starts the application. The key
	/// handlers are registered by hand, the way configuring registers them.
	private func makeWindow() -> MainWindow {
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let inputBar = window.inputContentView!
		inputBar.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
		window.contentView?.addSubview(inputBar)
		window.registerKeyHandlers()
		return window
	}

	private static func keyDown(keyCode: UInt16, characters: String) -> NSEvent? {
		NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: keyCode
		)
	}

	/// A window that shrinks to its minimum and grows again lays its columns and
	/// the input capsule's glass out twice before it is first drawn.
	@Test("Installing the content leaves the window at the size it was given")
	func installingTheContentKeepsTheSize() {
		let window = MainWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 1100, height: 760),
			styleMask: [.titled, .resizable], backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }

		window.configure()

		#expect(window.frame.width == 1100)
		#expect(window.contentRect(forFrameRect: window.frame).height >= 760)
	}

	/** Escape from the sidebar's search field or the find bar left full screen
	 before the field could clear or close itself. */
	@Test("Escape outside the message field is left to the view that has the keyboard")
	func escapeOutsideTheInputBarIsDeclined() throws {
		let window = makeWindow()
		let searchField = NSSearchField(frame: NSRect(x: 0, y: 100, width: 200, height: 24))
		window.contentView?.addSubview(searchField)
		#expect(window.makeFirstResponder(searchField))

		let escape = try #require(Self.keyDown(keyCode: KeyCode.escape.rawValue, characters: "\u{1B}"))

		#expect(window.performedCustomKeyboardEvent(escape) == false)
	}

	/** With "Tab does nothing", the window swallowed Tab and the keyboard could
	 not leave the message field. The window now declines the key, and the
	 field moves the keyboard to the next view instead of typing a tab. */
	@Test("A Tab the window declines moves the keyboard on instead of typing a tab")
	func declinedTabMovesTheKeyboardOn() {
		let window = makeWindow()
		let nextField = NSTextField(frame: NSRect(x: 0, y: 200, width: 200, height: 24))
		window.contentView?.addSubview(nextField)
		window.inputTextField.nextKeyView = nextField
		#expect(window.makeFirstResponder(window.inputTextField))

		window.inputTextField.doCommand(by: #selector(NSResponder.insertTab(_:)))

		#expect(window.inputTextField.string.isEmpty)
		#expect(window.inputBarHoldsKeyboardFocus == false)
	}

	/** The overlay only turned the conversation transparent. VoiceOver still
	 read the views under it, and Tab still reached the message field. */
	@Test("The loading overlay hides the message field and takes the keyboard from it")
	func overlayHidesTheInputBar() {
		let window = makeWindow()
		#expect(window.makeFirstResponder(window.inputTextField))

		window.setConversationObscured(true)

		#expect(window.inputContentView.isHidden)
		#expect(window.inputBarHoldsKeyboardFocus == false)
		#expect(window.columnModel.isConversationObscured)

		window.setConversationObscured(false)

		#expect(window.inputContentView.isHidden == false)
		#expect(window.columnModel.isConversationObscured == false)
	}

	@Test("Mark All as Read tells the server about the conversations it reads, and only those")
	func markingAllAsReadSendsReadMarkers() throws {
		let app = try #require(AppServices.delegate)
		let originalChatSession = app.chatSession
		defer { app.chatSession = originalChatSession }
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.enableCapability(.serverTime)
		session.enableCapability(.readMarker)
		session.isLoggedIn = true
		fixture.chatSession.sessions = [session]
		app.chatSession = fixture.chatSession

		let unread = try #require(session.findConversationOrCreate("#unread"))
		let read = try #require(session.findConversationOrCreate("#read"))
		for channel in [unread, read] {
			var line = ChatLine()
			line.command = "privmsg"
			line.lineType = .privateMessage
			line.messageIdentifier = "line-\(channel.name)"
			line.nickname = "peer"
			line.messageBody = "hello"
			line.receivedAt = Date(timeIntervalSince1970: 1_700_000_000)
			line.serverTimestamp = line.receivedAt
			Scrollback.shared.duplicates.indexChatLine(line, forView: channel.uniqueIdentifier)
		}
		defer {
			for channel in [unread, read] {
				Scrollback.shared.removeHistory(forView: channel.uniqueIdentifier, forget: true)
			}
		}
		unread.unreadCount = 2

		makeWindow().markAllAsRead()

		#expect(unread.isUnread == false)
		#expect(Set(session.readMarkers.pendingConversations.keys) == [unread.uniqueIdentifier])
		session.onReadMarkerTimer()
		#expect(session.sentLines.count == 1)
	}

	/// The bundled default size is 474 points tall, below the 500-point minimum
	/// content height, so Reset Window left the window smaller than a resize
	/// could make it.
	@Test("Reset Window never sizes the window below its minimum")
	func defaultFrameRespectsTheMinimumSize() {
		let window = makeWindow()
		window.contentMinSize = MainWindowConstants.minimumContentSize
		let minimum = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size

		let frame = window.defaultWindowFrame

		#expect(frame.width >= minimum.width)
		#expect(frame.height >= minimum.height)
	}
}

@Suite("Main window swipe policy")
struct MainWindowSwipePolicyTests {
	@Test(
		"A swipe needs the system setting and the application's own switch",
		arguments: [(true, true, true), (false, true, false), (true, false, false)]
	)
	func swipeNeedsBothSwitches(systemAllows: Bool, setting: Bool, isEnabled: Bool) {
		#expect(MainWindowSwipePolicy.isEnabled(
			systemAllowsSwipeTracking: systemAllows,
			swipeSetting: setting
		) == isEnabled)
	}

	/// The setting is stored under a name that once held a length, so a store
	/// can carry a number in place of a switch.
	@Test("A stored length reads as a switch: zero is off, anything else is on", arguments: [(0.0, false), (30.0, true)])
	func storedLengthReadsAsASwitch(stored: Double, isOn: Bool) {
		let key = SettingsKeys.Input.swipeBetweenConversations
		let container = GlasstualUserDefaults.container
		let original = container.persistedObject(forKey: key.name)
		defer { container.set(original, forKey: key.name) }

		container.set(stored, forKey: key.name)

		#expect(key.name == "Input -> Swipe Minimum Length")
		#expect(key.value == isOn)
	}

	@Test("Only a sideways gesture starts a swipe, and only at its first event")
	func onlyASidewaysStartBegins() {
		#expect(MainWindowSwipePolicy.beginsSwipe(
			phase: .began, scrollingDeltaX: -6, scrollingDeltaY: 1, isEnabled: true
		))
		#expect(MainWindowSwipePolicy.beginsSwipe(
			phase: .began, scrollingDeltaX: 1, scrollingDeltaY: 6, isEnabled: true
		) == false)
		#expect(MainWindowSwipePolicy.beginsSwipe(
			phase: .changed, scrollingDeltaX: -6, scrollingDeltaY: 0, isEnabled: true
		) == false)
		#expect(MainWindowSwipePolicy.beginsSwipe(
			phase: .began, scrollingDeltaX: -6, scrollingDeltaY: 0, isEnabled: false
		) == false)
		#expect(MainWindowSwipePolicy.beginsSwipe(
			phase: .began, scrollingDeltaX: 0, scrollingDeltaY: 0, isEnabled: true
		) == false)
	}

	@Test("A completed swipe turns back to the right and goes on to the left")
	func completedSwipeDirection() {
		#expect(MainWindowSwipePolicy.destination(gestureAmount: 1, phase: .ended, isComplete: true) == .previous)
		#expect(MainWindowSwipePolicy.destination(gestureAmount: -1, phase: .ended, isComplete: true) == .next)
	}

	/// The handler runs for every update and animation frame. Only the call that
	/// completes a swipe past the threshold may move the selection.
	@Test("Updates, animation frames and a swipe that fell short move nothing")
	func unfinishedSwipesMoveNothing() {
		#expect(MainWindowSwipePolicy.destination(gestureAmount: 0.4, phase: .changed, isComplete: false) == nil)
		#expect(MainWindowSwipePolicy.destination(gestureAmount: 0.8, phase: .ended, isComplete: false) == nil)
		#expect(MainWindowSwipePolicy.destination(gestureAmount: 0, phase: .cancelled, isComplete: true) == nil)
	}
}
