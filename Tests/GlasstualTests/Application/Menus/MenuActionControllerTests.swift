import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Menu action coordinator")
struct MenuActionControllerTests {
	private let activeStates: [SessionConnectionState] = [
		.init(transport: .preparingCredentials), .init(transport: .connecting), .init(transport: .connected),
	]

	private let stoppingStates: [SessionConnectionState] = [
		.init(transport: .preparingCredentials, shutdown: .quitting),
		.init(transport: .connecting, shutdown: .quitting),
		.init(transport: .connected, shutdown: .quitting),
		.init(transport: .preparingCredentials, shutdown: .disconnecting),
		.init(transport: .connecting, shutdown: .disconnecting),
		.init(transport: .connected, shutdown: .disconnecting),
		.init(transport: .connected, shutdown: .disconnectingAfterQuit),
	]

	@Test("Connection commands reject every stopping state")
	func serverConnectionActionsShareStateGuards() {
		let cases = [(SessionConnectionState(), true, false)]
			+ activeStates.map { ($0, false, true) }
			+ stoppingStates.map { ($0, false, false) }
		for (state, canConnect, canDisconnect) in cases {
			let session = TestServerSession()
			session.connectionState = state
			session.config.proxyType = .socks5
			let policy = MenuServerActionRules(session: session)
			#expect(policy.canConnect == canConnect)
			#expect(policy.canConnectWithoutProxy == canConnect)
			#expect(policy.canDisconnect == canDisconnect)
			session.isTerminating = true
			let terminatingPolicy = MenuServerActionRules(session: session)
			#expect(!terminatingPolicy.canConnect)
			#expect(!terminatingPolicy.canDisconnect)
		}
	}

	@Test("Proxy bypass requires a proxy and all connection commands require a session")
	func connectionCommandsRequireTheirTargets() {
		let session = TestServerSession()
		session.config.proxyType = .none
		#expect(MenuServerActionRules(session: session).canConnect)
		#expect(MenuServerActionRules(session: session).canConnectWithoutProxy == false)
		let noSession = MenuServerActionRules(session: nil)
		#expect(noSession.canConnect == false)
		#expect(noSession.canConnectWithoutProxy == false)
		#expect(noSession.canDisconnect == false)
		#expect(noSession.canCancelReconnect == false)
	}

	@Test("Cancel reconnect is eligible only while a live session is waiting")
	func cancelReconnectRequiresWaitingSession() {
		let session = TestServerSession()
		#expect(MenuServerActionRules(session: session).canCancelReconnect == false)
		session.reconnect.timer.start(3600, repeats: false)
		defer { session.reconnect.timer.stop() }
		#expect(MenuServerActionRules(session: session).canCancelReconnect)
		session.setConnectionShutdownForTesting(.disconnecting)
		#expect(MenuServerActionRules(session: session).canCancelReconnect == false)
		session.setConnectionShutdownForTesting(.none)
		session.setConnectionShutdownForTesting(.quitting)
		#expect(MenuServerActionRules(session: session).canCancelReconnect == false)
		session.setConnectionShutdownForTesting(.none)
		session.isTerminating = true
		#expect(MenuServerActionRules(session: session).canCancelReconnect == false)
	}

	@Test("Connection menu validation shares action eligibility without changing visibility")
	func connectionMenuPreservesVisibility() {
		for state in [SessionConnectionState()] + activeStates + stoppingStates {
			let controller = MenuActionController()
			let session = TestServerSession()
			controller.context.pointedSession = session
			session.connectionState = state
			let policy = MenuServerActionRules(session: session)
			let connect = NSMenuItem()
			connect.command = .connect
			let disconnect = NSMenuItem()
			disconnect.command = .disconnect

			#expect(controller.validator.validateCommand(connect) == policy.canConnect)
			#expect(controller.validator.validateCommand(disconnect) == policy.canDisconnect)
			#expect(connect.isHidden == (session.isConnecting || session.isConnected))
			#expect(disconnect.isHidden == (session.isConnecting == false && session.isConnected == false))
		}
	}

	@Test("Disconnect becomes disabled after its first invocation and cannot quit twice")
	func disconnectActionAndValidationAgree() throws {
		let controller = MenuActionController()
		let session = TestServerSession()
		controller.context.pointedSession = session
		let connection = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = connection
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		defer {
			session.cancelDelayedDisconnect()
			connection.close()
		}
		let item = NSMenuItem()
		item.command = .disconnect

		#expect(controller.validator.validateCommand(item))
		controller.disconnect(item)
		#expect(session.isQuitting)
		#expect(controller.validator.validateCommand(item) == false)
		#expect(item.isHidden == false)
		let delayedDisconnect = try #require(session.scheduled.delayedDisconnect)
		#expect(session.sentLines.count == 1)
		#expect((session.sentLines.firstObject as? String)?.hasPrefix("QUIT ") == true)
		let titleUpdateCount = session.recordedOutput.titleUpdates.count
		controller.disconnect(item)
		#expect(session.recordedOutput.titleUpdates.count == titleUpdateCount)
		#expect(session.sentLines.count == 1)
		#expect(delayedDisconnect.isActive)

		session.cancelDelayedDisconnect()
		connection.close()
		#expect(!session.isQuitting)
		#expect(!session.isConnected)
		#expect(controller.validator.validateCommand(item) == false)
		#expect(item.isHidden)
	}

	/// The action sends nothing until the session is logged in, so the item is
	/// off during registration.
	@Test("Change Nickname needs a registered connection, not merely a socket")
	func changeNicknameNeedsLogin() {
		let controller = MenuActionController()
		let session = TestServerSession()
		controller.context.pointedSession = session
		session.setConnectionTransportForTesting(.connected)
		let item = NSMenuItem()
		item.command = .changeNickname

		#expect(controller.validator.validateCommand(item) == false)
		session.markAsLoggedIn()
		#expect(controller.validator.validateCommand(item))
	}

	@Test("Delete Channel does nothing to a direct conversation")
	func deleteLeavesDirectConversations() throws {
		let controller = MenuActionController()
		let session = TestServerSession()
		let direct = try #require(session.findConversationOrCreate("friend", isDirect: true))
		controller.context.pointedSession = session
		controller.context.pointedConversation = direct

		controller.deleteConversation(nil)

		#expect(session.conversationList.contains { $0 === direct })
	}

	private func field(_ text: String, selecting range: NSRange) throws -> InputField {
		let field = InputField(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
		field.textStorage?.setAttributedString(NSAttributedString(string: text))
		field.setSelectedRange(range)
		return field
	}

	/// What the message field holds and which members are inserted into it.
	nonisolated struct NicknameInsertion: Sendable {
		let text: String
		let selection: NSRange
		let nicknames: [String]
	}

	/// The names go where the insertion point is, and the selection after them
	/// is measured in UTF-16, which is what a text view counts in.
	@Test("Nicknames are inserted over the selection and leave the insertion point after them", arguments: [
		NicknameInsertion(text: "", selection: NSRange(location: 0, length: 0), nicknames: ["alice"]),
		NicknameInsertion(text: "hello there", selection: NSRange(location: 6, length: 5), nicknames: ["alice", "bob"]),
		NicknameInsertion(text: "\u{1F600} hi", selection: NSRange(location: 3, length: 0), nicknames: ["carol"]),
	])
	func nicknamesReplaceTheSelection(_ insertion: NicknameInsertion) throws {
		let (text, selection) = (insertion.text, insertion.selection)
		let nicknames = insertion.nicknames
		let field = try field(text, selecting: selection)

		MenuActionController.insert(nicknames, into: field)

		let original = text as NSString
		let inserted = field.string as NSString
		let suffix = original.substring(from: NSMaxRange(selection))
		#expect(inserted.hasPrefix(original.substring(to: selection.location) + nicknames[0]))
		#expect(nicknames.allSatisfy { inserted.contains($0) })
		let insertionPoint = field.selectedRange()
		#expect(insertionPoint.length == 0)
		#expect(inserted.substring(from: insertionPoint.location) == suffix)
	}

	@Test("Each appearance menu item names the appearance it selects")
	func appearanceItemsNameOneAppearanceEach() {
		#expect(MenuCommand.appearanceSystem.preferredAppearance == .inherited)
		#expect(MenuCommand.appearanceLight.preferredAppearance == .light)
		#expect(MenuCommand.appearanceDark.preferredAppearance == .dark)
		#expect(MenuCommand.about.preferredAppearance == nil)
	}
}
