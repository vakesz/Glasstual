// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Pins which channel- and member-menu commands are enabled for each kind of
/// selection, so the requirement table can be changed without changing a result.
@MainActor
@Suite("Menu item validator")
struct MenuItemValidatorTests {
	/// A kind of selection. Each case names the server and conversation state
	/// the validator is asked about.
	enum Scene: CaseIterable, Sendable {
		case none
		case disconnectedChannel
		case console
		case query
		case channelParted
		case channelJoined
		case channelJoinedOp
		case channelRestrictedTopic
		case consoleIRCop
		case channelJoinedIRCop
	}

	nonisolated static let scenes = Scene.allCases

	nonisolated static let channelCommands: [MenuCommand] = [
		.toggleFavorite, .joinChannel, .leaveChannel, .addChannel, .viewConversationLogs, .modifyTopic,
		.modes, .channelModeManageAll, .bans, .channelModeModerated, .channelModeInviteOnly,
		.channelProperties, .copyChannelIdentifier, .deleteChannel, .closeQuery,
	]

	nonisolated static let ctcpCommands: [MenuCommand] = [
		.whois, .ctcp, .ctcpSendFile, .ctcpSendFileSecurely, .ctcpPing, .ctcpTime,
		.ctcpClientInfo, .ctcpVersion, .ctcpFinger, .ctcpUserInfo,
	]

	nonisolated static let operatorCommands: [MenuCommand] = [
		.ircOperator, .operatorSetVirtualHost, .operatorKill, .operatorShun, .operatorGline,
	]

	nonisolated static let memberCommands: [MenuCommand] = ctcpCommands + operatorCommands + [
		.inviteTo, .startDirectConversation, .ban, .kick, .kickban,
	]

	private struct Fixture {
		let controller = MenuActionController()
		let session = TestServerSession(configDictionary: ["nickname": "local"])
		let conversation: Conversation?
		let other: Conversation?
		/// The window the validator falls back to: one of the fixture's own with
		/// nothing selected, so a scene answers for what it set up and never for
		/// the selection in the application's window.
		let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
		                        styleMask: .borderless, backing: .buffered, defer: false)

		init(_ scene: Scene) throws {
			controller.context.mainWindowSource = { [window] in window }
			session.userNickname = "local"
			controller.context.pointedSession = scene == .none ? nil : session
			if scene == .none {
				conversation = nil
				other = nil
				return
			}
			if scene != .disconnectedChannel {
				session.markAsLoggedIn()
			}
			session.identity.isIRCop = scene == .consoleIRCop || scene == .channelJoinedIRCop
			other = session.findConversationOrCreate("#other")

			let selected: Conversation? = switch scene {
			case .console, .consoleIRCop: session.findConversationOrCreate("Server Traffic", isConsole: true)
			case .query: session.findConversationOrCreate("friend", isDirect: true)
			default: session.findConversationOrCreate("#chat")
			}
			conversation = selected
			controller.context.pointedConversation = selected

			switch scene {
			case .channelJoined, .channelJoinedOp, .channelRestrictedTopic, .channelJoinedIRCop:
				selected?.activate()
				selected?.addUser(session.findUserOrCreate("local"))
				if scene == .channelJoinedOp {
					selected?.changeMember("local", mode: ChannelModeSymbol(Character("o")), value: true)
				}
				if scene == .channelRestrictedTopic {
					_ = selected?.modeInfo?.updateModes("+t")
				}
			case .query:
				selected?.activate()
			default:
				break
			}
		}

		func isEnabled(_ command: MenuCommand) -> (Bool, NSMenuItem) {
			let item = NSMenuItem()
			item.command = command
			return (controller.validator.validateCommand(item), item)
		}
	}

	private static func expectedChannelCommands(_ scene: Scene) -> Set<MenuCommand> {
		let logs: Set<MenuCommand> = TranscriptFolderAccess.isWritingTranscripts ? [.viewConversationLogs] : []
		switch scene {
		case .none:
			return []
		case .disconnectedChannel:
			return logs.union([.toggleFavorite, .addChannel, .channelProperties, .copyChannelIdentifier, .deleteChannel])
		case .console, .consoleIRCop:
			return logs.union([.addChannel, .copyChannelIdentifier, .closeQuery])
		case .query:
			return logs.union([.toggleFavorite, .addChannel, .copyChannelIdentifier, .closeQuery])
		case .channelParted:
			return logs.union([
				.toggleFavorite, .joinChannel, .addChannel, .channelProperties, .copyChannelIdentifier, .deleteChannel,
			])
		case .channelJoined, .channelJoinedIRCop:
			return logs.union([
				.toggleFavorite, .leaveChannel, .addChannel, .bans, .modifyTopic,
				.channelProperties, .copyChannelIdentifier, .deleteChannel,
			])
		case .channelRestrictedTopic:
			return logs.union([
				.toggleFavorite, .leaveChannel, .addChannel, .bans,
				.channelProperties, .copyChannelIdentifier, .deleteChannel,
			])
		case .channelJoinedOp:
			return logs.union([
				.toggleFavorite, .leaveChannel, .addChannel, .bans, .modifyTopic,
				.modes, .channelModeManageAll, .channelModeModerated, .channelModeInviteOnly,
				.channelProperties, .copyChannelIdentifier, .deleteChannel,
			])
		}
	}

	private static func expectedMemberCommands(_ scene: Scene) -> Set<MenuCommand> {
		let people = Set(ctcpCommands)
		let operators = Set(operatorCommands)
		let management: Set<MenuCommand> = [.ban, .kick, .kickban]
		switch scene {
		case .none, .console, .consoleIRCop, .disconnectedChannel, .channelParted:
			return []
		case .query:
			return people
		case .channelJoined, .channelJoinedOp, .channelRestrictedTopic:
			return people.union(management).union([.inviteTo, .startDirectConversation])
		case .channelJoinedIRCop:
			return people.union(management).union(operators).union([.inviteTo, .startDirectConversation])
		}
	}

	@Test("Channel commands are enabled only where the selection supports them", arguments: scenes)
	func channelCommandEnablement(scene: Scene) throws {
		let fixture = try Fixture(scene)
		let expected = Self.expectedChannelCommands(scene)
		for command in Self.channelCommands {
			let (enabled, _) = fixture.isEnabled(command)
			#expect(enabled == expected.contains(command), "\(command) in \(scene)")
		}
	}

	@Test("Member commands are enabled only where the selection supports them", arguments: scenes)
	func memberCommandEnablement(scene: Scene) throws {
		let fixture = try Fixture(scene)
		let expected = Self.expectedMemberCommands(scene)
		for command in Self.memberCommands {
			let (enabled, _) = fixture.isEnabled(command)
			#expect(enabled == expected.contains(command), "\(command) in \(scene)")
		}
	}

	/// Enabled means that choosing the command does something: a command about
	/// members has members to act on, and one about a channel has a channel.
	@Test("An enabled command has something to act on", arguments: scenes)
	func enabledCommandsHaveATarget(scene: Scene) throws {
		let fixture = try Fixture(scene)
		let memberCommands = Set(Self.memberCommands + Self.rankCommands + [
			.changeColor, .messagePrivatelyInChannel, .banAccount, .giveHalfop, .takeHalfop,
			.addIgnore, .modifyIgnore, .removeIgnore,
		])
		let channelCommands: Set<MenuCommand> = [
			.joinChannel, .leaveChannel, .deleteChannel, .channelProperties, .modifyTopic, .modes,
			.channelModeManageAll, .channelModeModerated, .channelModeInviteOnly, .toggleMemberList,
			.bans, .banExceptions, .inviteExceptions, .quiets, .transcriptChannelMenu,
		]
		let context = fixture.controller.context

		context.withContext(.members([member("alice", hostmask: true)])) {
			for command in MenuCommand.allCases {
				let (enabled, item) = fixture.isEnabled(command)
				guard enabled else { continue }
				if memberCommands.contains(command) {
					#expect(context.selectedMembers(for: item).isEmpty == false, "\(command) in \(scene)")
				}
				if command == .muteUser || command == .unmuteUser {
					#expect(context.muteTarget(for: item) != nil, "\(command) in \(scene)")
				}
				if channelCommands.contains(command) {
					#expect(fixture.conversation?.isChannel == true, "\(command) in \(scene)")
				}
			}
		}
	}

	@Test("Change Color needs exactly one member", arguments: [0, 1, 2])
	func changeColorNeedsOneMember(count: Int) throws {
		let fixture = try Fixture(.channelJoined)
		let members = (0 ..< count).map { member("user\($0)") }
		fixture.controller.context.withContext(.members(members)) {
			#expect(fixture.isEnabled(.changeColor).0 == (count == 1))
		}
	}

	/// The fixture's window shows no transcript, whatever the scene selects.
	@Test("Commands that act on the transcript need one", arguments: [Scene.none, .channelJoined])
	func transcriptCommandsNeedATranscript(scene: Scene) throws {
		let fixture = try Fixture(scene)
		try #require(fixture.controller.context.selectedViewController == nil)
		for command in [
			MenuCommand.findText, .findNext, .findPrevious, .useSelectionForFind, .markAllRead, .clearScrollback,
			.increaseFont, .increaseFontUnshifted, .decreaseFont, .actualSize, .nextHighlight, .previousHighlight,
			.jumpToPresent,
		] {
			#expect(fixture.isEnabled(command).0 == false, "\(command)")
		}
	}

	@Test("Moving between servers and channels needs a server")
	func navigationNeedsASession() throws {
		let empty = try Fixture(.none)
		let selected = try Fixture(.console)
		for command in [MenuCommand.nextServer, .previousServer, .nextChannel, .previousChannel, .nextUnreadChannel] {
			#expect(empty.isEnabled(command).0 == false, "\(command)")
			#expect(selected.isEnabled(command).0, "\(command)")
		}
	}

	@Test("Join and Leave show only the one that applies", arguments: scenes)
	func joinAndLeaveVisibility(scene: Scene) throws {
		let fixture = try Fixture(scene)
		let joined = fixture.isEnabled(.leaveChannel).0
		#expect(fixture.isEnabled(.joinChannel).1.isHidden == joined)
		#expect(fixture.isEnabled(.leaveChannel).1.isHidden == (joined == false))
	}

	@Test("The favorite item names the action it would take")
	func favoriteTitleFollowsState() throws {
		let fixture = try Fixture(.channelParted)
		let pin = fixture.isEnabled(.toggleFavorite).1.title
		let conversation = try #require(fixture.conversation)
		var config = conversation.config
		config.isFavorite = true
		conversation.updateConfig(config)
		let unpin = fixture.isEnabled(.toggleFavorite).1.title
		#expect(pin == String(localized: .Sidebar.pinFavorite))
		#expect(unpin == String(localized: .Sidebar.unpinFavorite))
	}

	@Test("Mode toggles tick while their mode is set")
	func modeTogglesTickWhenSet() throws {
		let fixture = try Fixture(.channelJoinedOp)
		#expect(fixture.isEnabled(.channelModeModerated).1.state == .off)
		#expect(fixture.isEnabled(.channelModeInviteOnly).1.state == .off)
		_ = fixture.conversation?.modeInfo?.updateModes("+mi")
		#expect(fixture.isEnabled(.channelModeModerated).1.state == .on)
		#expect(fixture.isEnabled(.channelModeInviteOnly).1.state == .on)
	}

	@Test("List commands follow the server's list support while joined")
	func listCommandsFollowServerSupport() throws {
		let fixture = try Fixture(.channelJoined)
		let lists: [(MenuCommand, ISupportListKind)] = [
			(.banExceptions, .banException), (.inviteExceptions, .inviteException), (.quiets, .quiet),
		]
		for (command, kind) in lists {
			#expect(fixture.isEnabled(command).0 == fixture.session.supportInfo.isListSupported(kind))
		}
		fixture.session.supportInfo.processConfigurationData("EXCEPTS=e INVEX=I")
		#expect(fixture.isEnabled(.banExceptions).0)
		#expect(fixture.isEnabled(.inviteExceptions).0)
		let parted = try Fixture(.channelParted)
		parted.session.supportInfo.processConfigurationData("EXCEPTS=e INVEX=I")
		#expect(parted.isEnabled(.banExceptions).0 == false)
		#expect(parted.isEnabled(.inviteExceptions).0 == false)
		#expect(parted.isEnabled(.quiets).0 == false)
	}

	@Test("Quiets are offered only where the server lists them among its list modes")
	func quietsFollowChannelModes() throws {
		let fixture = try Fixture(.channelJoined)
		fixture.session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst")
		#expect(fixture.isEnabled(.quiets).0 == false)
		fixture.session.supportInfo.processConfigurationData("CHANMODES=beIq,k,l,imnpst")
		#expect(fixture.isEnabled(.quiets).0)
	}

	// MARK: Member selections

	private func member(_ name: String, modes: String = "", hostmask: Bool = false) -> Member {
		var user = User(nickname: name)
		if hostmask {
			user.username = "ident"
			user.address = "host.example"
		}
		var member = Member(user: user, prefixes: UserPrefixTable())
		member.modes = ChannelModeSymbolSet(letters: modes)
		return member
	}

	struct RankCase: Sendable {
		let label: String
		let modes: [String]
		let enabled: Set<MenuCommand>
	}

	nonisolated static let rankCases: [RankCase] = [
		RankCase(label: "no rank", modes: [""], enabled: [.giveOp, .giveVoice]),
		RankCase(label: "voiced", modes: ["v"], enabled: [.giveOp, .takeVoice]),
		RankCase(label: "operator", modes: ["o"], enabled: [.takeOp, .giveVoice]),
		RankCase(label: "multiple", modes: ["o", "v"], enabled: [.giveOp, .takeOp, .giveVoice, .takeVoice]),
		RankCase(label: "none selected", modes: [], enabled: []),
	]

	nonisolated static let rankCommands: [MenuCommand] = [.giveOp, .takeOp, .giveVoice, .takeVoice]

	@Test("Rank commands compare against a single member and apply to a multiple selection", arguments: rankCases)
	func rankCommands(rankCase: RankCase) throws {
		let fixture = try Fixture(.channelJoined)
		let members = rankCase.modes.enumerated().map { member("user\($0.offset)", modes: $0.element) }
		fixture.controller.context.withContext(.members(members)) {
			for command in Self.rankCommands {
				#expect(
					fixture.controller.validator.validateCommand(menuItem(command)) == rankCase.enabled.contains(command),
					"\(command) for \(rankCase.label)"
				)
			}
		}
	}

	@Test("Rank commands need an active channel on a registered connection", arguments: [Scene.none, .console, .query, .channelParted])
	func rankCommandsNeedActiveChannel(scene: Scene) throws {
		let fixture = try Fixture(scene)
		fixture.controller.context.withContext(.members([member("alice")])) {
			for command in Self.rankCommands + [.giveHalfop, .takeHalfop] {
				#expect(fixture.controller.validator.validateCommand(menuItem(command)) == false, "\(command)")
			}
		}
	}

	@Test("Half-op commands need the server to know the rank")
	func halfOpCommandsFollowPrefixSupport() throws {
		let fixture = try Fixture(.channelJoined)
		let supported = fixture.session.supportInfo.modeSymbolIsUserPrefix("h")
		fixture.controller.context.withContext(.members([member("alice")])) {
			#expect(fixture.controller.validator.validateCommand(menuItem(.giveHalfop)) == supported)
			#expect(fixture.controller.validator.validateCommand(menuItem(.takeHalfop)) == false)
		}
		fixture.session.supportInfo.processConfigurationData("PREFIX=(qaohv)~&@%+")
		fixture.controller.context.withContext(.members([member("alice"), member("bob")])) {
			#expect(fixture.controller.validator.validateCommand(menuItem(.giveHalfop)))
			#expect(fixture.controller.validator.validateCommand(menuItem(.takeHalfop)))
		}
		fixture.controller.context.withContext(.members([member("alice", modes: "h")])) {
			#expect(fixture.controller.validator.validateCommand(menuItem(.giveHalfop)) == false)
			#expect(fixture.controller.validator.validateCommand(menuItem(.takeHalfop)))
		}
	}

	@Test("Ban Account needs account bans on the server and a known account for every member")
	func banAccountFollowsServerSupportAndAccounts() throws {
		let fixture = try Fixture(.channelJoined)
		let validator = fixture.controller.validator
		var known = member("alice")
		known.user.account = "alice-acct"
		var other = member("bob")
		other.user.account = "bob-acct"
		let anonymous = member("carol")

		func validates(_ members: [Member]) -> Bool {
			fixture.controller.context.withContext(.members(members)) {
				validator.validateCommand(menuItem(.banAccount))
			}
		}

		/* The server has not announced account bans. */
		#expect(validates([known]) == false)

		fixture.session.supportInfo.processConfigurationData("EXTBAN=~,a ACCOUNTEXTBAN=account")

		#expect(validates([known]))
		#expect(validates([known, other]))
		#expect(validates([anonymous]) == false)
		#expect(validates([known, anonymous]) == false)
		#expect(validates([]) == false)
	}

	@Test("Ban Account needs an active channel on a registered connection", arguments: [Scene.none, .console, .query, .channelParted])
	func banAccountNeedsActiveChannel(scene: Scene) throws {
		let fixture = try Fixture(scene)
		fixture.session.supportInfo.processConfigurationData("EXTBAN=~,a ACCOUNTEXTBAN=account")
		var known = member("alice")
		known.user.account = "alice-acct"

		fixture.controller.context.withContext(.members([known])) {
			#expect(fixture.controller.validator.validateCommand(menuItem(.banAccount)) == false)
		}
	}

	private func menuItem(_ command: MenuCommand) -> NSMenuItem {
		let item = NSMenuItem()
		item.command = command
		return item
	}

	@Test("Ignore commands need one member with a hostmask and follow the existing entry")
	func ignoreCommandsFollowEntry() throws {
		let fixture = try Fixture(.channelJoined)
		let validator = fixture.controller.validator
		func results() -> [Bool] {
			[MenuCommand.addIgnore, .modifyIgnore, .removeIgnore].map { validator.validateCommand(menuItem($0)) }
		}

		fixture.controller.context.withContext(.members([member("alice", hostmask: true)])) {
			#expect(results() == [true, false, false])
		}
		fixture.controller.context.withContext(.members([member("alice")])) {
			#expect(results() == [false, false, false])
		}
		fixture.controller.context.withContext(.members([member("alice", hostmask: true), member("bob", hostmask: true)])) {
			#expect(results() == [false, false, false])
		}
		fixture.controller.context.withContext(.members([])) {
			#expect(results() == [false, false, false])
		}

		var configuration = fixture.session.config
		configuration.ignoreList = [AddressBookEntry.newIgnoreEntry(forHostmask: "alice!*@*")]
		fixture.session.updateConfig(configuration)
		fixture.controller.context.withContext(.members([member("alice", hostmask: true)])) {
			#expect(results() == [false, true, true])
		}

		let console = try Fixture(.console)
		console.controller.context.withContext(.members([member("alice", hostmask: true)])) {
			#expect([MenuCommand.addIgnore, .modifyIgnore, .removeIgnore].map {
				console.controller.validator.validateCommand(menuItem($0))
			} == [false, false, false])
		}
	}

	@Test("A bouncer network cannot be duplicated, and its account can")
	func duplicateServerExcludesBouncerNetworks() throws {
		let fixture = try Fixture(.console)
		let validator = fixture.controller.validator

		#expect(validator.validateCommand(menuItem(.duplicateServer)))

		fixture.session.config.bouncerNetwork = BouncerNetworkBinding(parentIdentifier: "parent", networkIdentifier: "1")

		#expect(validator.validateCommand(menuItem(.duplicateServer)) == false)
		#expect(validator.validateCommand(menuItem(.serverProperties)))
	}

	@Test("Register Account follows whether the session can register")
	func registerAccountFollowsAvailability() {
		let controller = MenuActionController()
		let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
		                        styleMask: .borderless, backing: .buffered, defer: false)
		controller.context.mainWindowSource = { window }
		let session = TestServerSession(configDictionary: ["nickname": "local"])
		controller.context.pointedSession = session
		let validate = { controller.validator.validateCommand(menuItem(.registerAccount)) }

		// Disconnected: Glasstual connects to register.
		#expect(validate())

		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.addCapabilityFacts(.isIdentifiedWithSASL)
		#expect(validate() == false)

		session.removeCapabilityFacts(.isIdentifiedWithSASL)
		session.config.bouncerNetwork = BouncerNetworkBinding(parentIdentifier: "parent", networkIdentifier: "1")
		#expect(validate() == false)

		session.config.bouncerNetwork = nil
		session.addCapabilityFacts(.accountRegistration)
		#expect(validate())
		session.accountRegistration.register(
			AccountRegistrationRequest(account: .currentNickname, email: nil, password: "pw"),
			observer: { _ in }
		)
		#expect(session.accountRegistration.stage == .sent)
		#expect(validate() == false)
	}
}
