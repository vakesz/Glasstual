// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Main window title content")
struct MainWindowTitleContentTests {
	@Test("No selection uses the application identity without a subtitle")
	func noSelectionUsesApplicationIdentity() {
		let content = MainWindowTitleContent(session: nil, conversation: nil)

		#expect(content.title == ApplicationInfo.applicationName())
		#expect(content.subtitle.isEmpty)
	}

	@Test("A server selection composes status, nickname, and address in order")
	func serverSelectionComposition() {
		let session = TestServerSession()
		session.config.connectionName = "Libera"
		session.endpoints.current = ServerEndpoint(serverAddress: "irc.example.test")
		session.userNickname = "Alice"

		let content = MainWindowTitleContent(session: session, conversation: nil)

		#expect(content.title == "Libera")
		#expect(content.subtitle == [
			MainWindowConnectionStatus.disconnected.title,
			"Alice",
			"irc.example.test",
		].joined(separator: " · "))
	}

	/** The subtitle is one line under a unified toolbar, so it truncates: it
	 used to carry status, network, nickname, member count and the channel's
	 mode string, and the mode string is what survived on a narrow window. */
	@Test("A channel selection carries its status, network and member count, and nothing else")
	func channelSelectionComposition() {
		let session = TestServerSession()
		session.config.connectionName = "Libera"
		session.userNickname = "Alice"
		let channel = Conversation(config: ConversationConfig(name: "#swift"))

		let content = MainWindowTitleContent(session: session, conversation: channel)

		#expect(content.title == "#swift")
		#expect(content.subtitle == [
			MainWindowConnectionStatus.disconnected.title,
			"Libera",
			MainWindowTitleContent.memberCount(0),
		].joined(separator: " · "))
	}

	/// The reader's own nickname belongs to the connection, so it is on the
	/// server row -- where the away marker is a format string rather than a
	/// catalog value beginning with a space.
	@Test("An away nickname is marked on the server row")
	func awayNicknameIsMarked() {
		let session = TestServerSession()
		session.config.connectionName = "Libera"
		session.userNickname = "Alice"
		session.away.isAway = true

		let content = MainWindowTitleContent(session: session, conversation: nil)

		#expect(content.subtitle.contains("Alice (away)"))
	}

	@Test(
		"Disconnecting outranks connecting and logging on",
		arguments: [SessionConnectionState.Transport.preparingCredentials, .connecting, .connected],
		[
			(SessionConnectionState.Shutdown.quitting, false), (.quitting, true),
			(.disconnecting, false), (.disconnecting, true),
		]
	)
	func disconnectingStatusTakesPrecedence(
		transport: SessionConnectionState.Transport,
		ending: (shutdown: SessionConnectionState.Shutdown, loggedIn: Bool)
	) {
		let (shutdown, loggedIn) = ending
		let session = TestServerSession()
		session.connectionState = SessionConnectionState(transport: transport, shutdown: shutdown)
		session.isLoggedIn = loggedIn
		let content = MainWindowTitleContent(session: session, conversation: nil)
		#expect(content.subtitle.hasPrefix(MainWindowConnectionStatus.disconnecting.title))
	}

	@Test("The native window updates a selected child's status when its session changes")
	func selectedChildReceivesSessionTitleUpdates() {
		let window = MainWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
		let session = TestServerSession()
		session.config.connectionName = "Test Network"
		session.userNickname = "Alice"
		let channel = Conversation(config: ConversationConfig(name: "#swift"))
		channel.associatedSession = session
		window.selection.adopt(channel)
		window.updateTitle()

		let phases: [MainWindowConnectionStatus?] = [
			.disconnected, .connecting, .loggingOn, nil, .disconnecting, .disconnected,
		]
		for status in phases {
			session.connectionState = switch status {
			case .disconnected: SessionConnectionState()
			case .connecting: SessionConnectionState(transport: .connecting)
			case .loggingOn: SessionConnectionState(transport: .connected)
			case .disconnecting: SessionConnectionState(transport: .connected, shutdown: .quitting)
			case nil: SessionConnectionState(transport: .connected)
			default: SessionConnectionState()
			}
			session.isLoggedIn = status == nil || status == .disconnecting
			window.updateTitle(for: session)

			#expect(window.selectedItem === channel)
			#expect(window.title == "#swift")
			let expectedSubtitle = [
				status?.title,
				"Test Network",
				MainWindowTitleContent.memberCount(0),
			].compactMap(\.self).joined(separator: " · ")
			#expect(window.subtitle == expectedSubtitle)
			#expect(window.accessibilityIdentifier() == "main-window")
			#expect(window.accessibilityTitle() == "#swift, " + expectedSubtitle)
		}
	}

	@Test("Unselected siblings and other networks do not update the native title")
	func unrelatedItemsDoNotUpdateTitle() {
		let window = MainWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
		let session = TestServerSession()
		session.config.connectionName = "Test Network"
		let selected = Conversation(config: ConversationConfig(name: "#selected"))
		selected.associatedSession = session
		let sibling = Conversation(config: ConversationConfig(name: "#other"))
		sibling.associatedSession = session
		window.selection.adopt(selected)
		window.updateTitle()
		let subtitle = window.subtitle
		let accessibleTitle = window.accessibilityTitle()

		session.setConnectionTransportForTesting(.connecting)
		window.updateTitle(for: sibling)
		window.updateTitle(for: TestServerSession())
		#expect(window.subtitle == subtitle)
		#expect(window.accessibilityTitle() == accessibleTitle)

		window.updateTitle(for: selected)
		#expect(window.subtitle.hasPrefix(MainWindowConnectionStatus.connecting.title))
	}

	@Test("A selected child's native title distinguishes waiting, cancelled, and retrying connections")
	func reconnectTitleTransitions() {
		let window = MainWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
		let session = TestServerSession()
		let channel = Conversation(config: ConversationConfig(name: "#swift"))
		channel.associatedSession = session
		window.selection.adopt(channel)
		session.reconnect.timer.start(3600, repeats: false)
		defer { session.reconnect.timer.stop() }
		window.updateTitle(for: session)
		#expect(window.subtitle.hasPrefix(MainWindowConnectionStatus.waitingToReconnect.title))
		#expect(window.accessibilityTitle() == window.title + ", " + window.subtitle)

		session.cancelReconnect()
		window.updateTitle(for: session)
		#expect(window.subtitle.hasPrefix(MainWindowConnectionStatus.disconnected.title))
		session.setConnectionTransportForTesting(.connecting)
		for mode in [SessionConnectMode.reconnect, .retry] {
			session.connectType = mode
			window.updateTitle(for: session)
			#expect(window.subtitle.hasPrefix(MainWindowConnectionStatus.reconnecting.title))
			#expect(window.accessibilityTitle() == window.title + ", " + window.subtitle)
		}
	}

	@Test("Server selection and clearing selection replace both native and accessible titles")
	func serverAndEmptySelectionReplaceAccessibleTitle() {
		let window = MainWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
		let session = TestServerSession()
		session.config.connectionName = "Test Network"
		window.selection.adopt(session)
		window.updateTitle(for: session)
		#expect(window.title == "Test Network")
		#expect(window.accessibilityTitle() == window.title + ", " + window.subtitle)

		session.setConnectionShutdownForTesting(.disconnecting)
		window.updateTitle(for: session)
		#expect(window.subtitle.hasPrefix(MainWindowConnectionStatus.disconnecting.title))
		#expect(window.accessibilityTitle() == window.title + ", " + window.subtitle)

		window.selection.adopt(nil)
		window.updateTitle()
		#expect(window.title == ApplicationInfo.applicationName())
		#expect(window.subtitle.isEmpty)
		#expect(window.accessibilityTitle() == ApplicationInfo.applicationName())
		#expect(window.accessibilityIdentifier() == "main-window")
	}
}
