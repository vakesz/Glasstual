// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/** Keychain items are filed under the identifiers of the models that own them,
 so a file that sends a known session somewhere new would carry that
 session's passwords there. The plan turns such a session into a different
 network, and says so. */
@MainActor
@Suite("Settings transfer plan")
struct SettingsTransferPlanTests {
	private static let home = SettingsRiskyChange.Endpoint(host: "irc.example.test", port: 6697, isEncrypted: true)

	private func existingSession() -> ServerConfig {
		var config = ServerConfig(connectionName: "Example")
		config.nickname = "TestNick"
		config.username = "test"
		config.realName = "Test User"
		config.awayNickname = ""
		config.serverList = [ServerEndpoint(serverAddress: "irc.example.test", serverPort: 6697, prefersSecuredConnection: true)]
		config.conversationList = [ConversationConfig(name: "#test")]
		return config
	}

	private func makePlan(
		importing imported: ServerConfig,
		over existing: [ServerConfig],
		mode: SettingsTransferMode = .merge,
		source: SettingsArchive.Source = .portable,
		omittingCommands: Bool = false
	) throws -> SettingsTransferPlan {
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		var archive = SettingsArchive(values: [:], unset: [], sessions: [imported])
		archive.source = source
		if omittingCommands {
			archive.omittedConnectCommands = [imported.uniqueIdentifier]
		}
		return try SettingsTransferPlan(
			archive: archive,
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: existing),
			mode: mode
		)
	}

	private func moved(_ existing: ServerConfig, to host: String) -> ServerConfig {
		var imported = existing
		imported.serverList[0].serverAddress = host
		return imported
	}

	@Test("A session that keeps its endpoint is updated in place")
	func sameEndpointKeepsIdentity() throws {
		let existing = existingSession()
		var imported = existing
		imported.nickname = "Renamed"

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.result.sessions?.map(\.uniqueIdentifier) == [existing.uniqueIdentifier])
		#expect(plan.updatedSessions == ["Example"])
		#expect(plan.addedSessions.isEmpty)
		#expect(plan.riskyChanges.contains {
			if case .serverEndpoint = $0 {
				true
			} else {
				false
			}
		} == false)
	}

	@Test("A new host becomes a separate network with identities nothing is stored under")
	func movedHostIsANewNetwork() throws {
		var existing = existingSession()
		existing.loginCommands = ["/msg NickServ IDENTIFY secret"]
		existing.identityClientSideCertificate = Data([1, 2, 3])
		var imported = moved(existing, to: "irc.other.test")
		imported.loginCommands = []
		imported.identityClientSideCertificate = nil

		let plan = try makePlan(importing: imported, over: [existing], omittingCommands: true)

		let sessions = try #require(plan.result.sessions)
		#expect(sessions.count == 2)
		#expect(sessions[0] == existing)
		let created = sessions[1]
		#expect(created.uniqueIdentifier != existing.uniqueIdentifier)
		#expect(created.serverList[0].uniqueIdentifier != existing.serverList[0].uniqueIdentifier)
		#expect(created.conversationList[0].uniqueIdentifier != existing.conversationList[0].uniqueIdentifier)
		#expect(created.serverList[0].serverAddress == "irc.other.test")
		#expect(created.pendingNicknamePassword == .unchanged)
		#expect(created.serverList[0].pendingServerPassword == .unchanged)
		#expect(created.loginCommands.isEmpty)
		#expect(created.identityClientSideCertificate == nil)
		#expect(plan.addedSessions == ["Example"])
		#expect(plan.updatedSessions.isEmpty)
		#expect(plan.removedSessions.isEmpty)
		#expect(plan.riskyChanges.contains(.serverEndpoint(
			server: "Example",
			from: Self.home,
			to: .init(host: "irc.other.test", port: 6697, isEncrypted: true),
			outcome: .newServerExistingKept
		)))
		#expect(plan.riskyChanges.contains {
			if case .newDestination = $0 {
				true
			} else {
				false
			}
		} == false)
	}

	@Test("Restore replaces the session, whose history is not carried over")
	func restoreReplacesTheMovedSession() throws {
		let existing = existingSession()

		let plan = try makePlan(importing: moved(existing, to: "irc.other.test"), over: [existing], mode: .restore)

		let sessions = try #require(plan.result.sessions)
		#expect(sessions.count == 1)
		#expect(sessions[0].uniqueIdentifier != existing.uniqueIdentifier)
		#expect(plan.removedSessions == ["Example"])
		#expect(plan.addedSessions == ["Example"])
		#expect(plan.riskyChanges.contains { change in
			if case .serverEndpoint(_, _, _, .newServerExistingRemoved) = change {
				true
			} else {
				false
			}
		})
	}

	@Test("A new port or a new proxy is a new destination too", arguments: ["port", "proxy"])
	func portAndProxyMoveCredentials(_ change: String) throws {
		var existing = existingSession()
		existing.proxyType = .socks5
		existing.proxyAddress = "proxy.example.test"
		var imported = existing
		if change == "port" {
			imported.serverList[0].serverPort = 6667
		} else {
			imported.proxyAddress = "proxy.other.test"
		}

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.result.sessions?.count == 2)
		#expect(plan.addedSessions == ["Example"])
	}

	@Test("Dropping a server sends credentials nowhere new")
	func narrowedServerListKeepsIdentity() throws {
		var existing = existingSession()
		existing.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))
		var imported = existing
		imported.serverList.removeLast()

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.result.sessions?.map(\.uniqueIdentifier) == [existing.uniqueIdentifier])
	}

	@Test("Turning encryption off is shown but keeps the session")
	func encryptionChangeIsShown() throws {
		let existing = existingSession()
		var imported = existing
		imported.serverList[0].prefersSecuredConnection = false

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.result.sessions?.map(\.uniqueIdentifier) == [existing.uniqueIdentifier])
		#expect(plan.riskyChanges.contains(.serverEndpoint(
			server: "Example",
			from: Self.home,
			to: .init(host: "irc.example.test", port: 6697, isEncrypted: false),
			outcome: .sameServer
		)))
	}

	@Test("Turning encryption off for a server that is not the first is shown")
	func laterServerEncryptionChangeIsShown() throws {
		var existing = existingSession()
		existing.serverList.append(
			ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697, prefersSecuredConnection: true)
		)
		var imported = existing
		imported.serverList[1].prefersSecuredConnection = false

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.riskyChanges == [.serverEndpoint(
			server: "Example",
			from: .init(host: "backup.example.test", port: 6697, isEncrypted: true),
			to: .init(host: "backup.example.test", port: 6697, isEncrypted: false),
			outcome: .sameServer
		)])
		#expect(try makePlan(importing: existing, over: [imported]).riskyChanges.isEmpty)
	}

	@Test("A WebSocket server that moves is named once")
	func movedWebSocketServerIsNamedOnce() throws {
		var existing = existingSession()
		existing.serverList[0].transport = .webSocket
		let imported = moved(existing, to: "irc.other.test")

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(hasEndpointLine(plan))
		#expect(newDestinations(in: plan).isEmpty)
	}

	@Test("A new session cannot take over the password of a server this Mac knows")
	func foreignServerIdentifierIsReplaced() throws {
		let existing = existingSession()
		var imported = ServerConfig(connectionName: "Other")
		imported.serverList = existing.serverList
		imported.serverList[0].serverAddress = "irc.other.test"

		let plan = try makePlan(importing: imported, over: [existing])

		let sessions = try #require(plan.result.sessions)
		#expect(sessions.count == 2)
		#expect(sessions[0] == existing)
		#expect(sessions[1].serverList[0].serverAddress == "irc.other.test")
		#expect(sessions[1].serverList[0].uniqueIdentifier != existing.serverList[0].uniqueIdentifier)
	}

	@Test("A new session cannot take over the key of a channel this Mac knows")
	func foreignChannelIdentifierIsReplaced() throws {
		let existing = existingSession()
		var imported = ServerConfig(connectionName: "Other")
		imported.serverList = [ServerEndpoint(serverAddress: "irc.other.test")]
		imported.conversationList = existing.conversationList

		let sessions = try #require(try makePlan(importing: imported, over: [existing]).result.sessions)

		#expect(sessions[1].conversationList[0].uniqueIdentifier != existing.conversationList[0].uniqueIdentifier)
	}

	@Test("Two known servers that trade identifiers do not trade passwords")
	func swappedServerIdentifiersAreReplaced() throws {
		var existing = existingSession()
		existing.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))
		var imported = existing
		imported.serverList[0].uniqueIdentifier = existing.serverList[1].uniqueIdentifier
		imported.serverList[1].uniqueIdentifier = existing.serverList[0].uniqueIdentifier
		var reordered = existing
		reordered.serverList.swapAt(0, 1)

		let sessions = try #require(try makePlan(importing: imported, over: [existing]).result.sessions)
		#expect(sessions.count == 2)
		#expect(sessions[0] == existing)
		#expect(Set(sessions[1].serverList.map(\.uniqueIdentifier))
			.isDisjoint(with: existing.serverList.map(\.uniqueIdentifier)))
		#expect(try makePlan(importing: reordered, over: [existing]).result.sessions?.count == 1)
	}

	private func abandonedRoutes(
		from existing: ConnectionProxyKind, to imported: ConnectionProxyKind
	) throws -> [SettingsRiskyChange.Route] {
		var before = existingSession()
		before.proxyType = existing
		before.proxyAddress = "proxy.example.test"
		var after = before
		after.proxyType = imported
		return try makePlan(importing: after, over: [before]).riskyChanges.compactMap {
			if case let .routeAbandoned(_, route) = $0 {
				route
			} else {
				nil
			}
		}
	}

	@Test("Giving up Tor is shown whatever replaces it", arguments: [ConnectionProxyKind.none, .automatic, .socks5, .HTTP])
	func abandonedTorIsShown(_ replacement: ConnectionProxyKind) throws {
		#expect(try abandonedRoutes(from: .tor, to: replacement) == [.tor])
		#expect(try abandonedRoutes(from: .tor, to: .tor).isEmpty)
		#expect(try abandonedRoutes(from: replacement, to: .tor).isEmpty)
	}

	@Test("Giving up a proxy is shown", arguments: [ConnectionProxyKind.none, .automatic])
	func abandonedProxyIsShown(_ replacement: ConnectionProxyKind) throws {
		let port = existingSession().proxyPort

		#expect(try abandonedRoutes(from: .socks5, to: replacement) == [.proxy(host: "proxy.example.test", port: port)])
		#expect(try abandonedRoutes(from: .HTTP, to: replacement) == [.proxy(host: "proxy.example.test", port: port)])
		#expect(try abandonedRoutes(from: replacement, to: .socks5).isEmpty)
	}

	@Test("Turning certificate checking off is shown, and leaving it on is not")
	func certificateValidationIsShown() throws {
		let existing = existingSession()
		var disabled = existing
		disabled.validateServerCertificateChain = false

		let shown = try makePlan(importing: disabled, over: [existing])
		let quiet = try makePlan(importing: existing, over: [existing])

		#expect(shown.riskyChanges.contains(.certificateValidationDisabled(server: "Example")))
		#expect(shown.result.sessions?.map(\.uniqueIdentifier) == [existing.uniqueIdentifier])
		#expect(quiet.riskyChanges.contains(.certificateValidationDisabled(server: "Example")) == false)
	}

	@Test("The same file makes the same network, so a second import updates it")
	func derivedIdentitiesAreStable() throws {
		let existing = existingSession()
		let imported = moved(existing, to: "irc.other.test")
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		let first = try makePlan(importing: imported, over: [existing])
		let again = try makePlan(importing: imported, over: [existing])
		#expect(first.result.sessions?[1].uniqueIdentifier == again.result.sessions?[1].uniqueIdentifier)

		let second = try SettingsTransferPlan(
			archive: SettingsArchive(values: [:], unset: [], sessions: [imported]),
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: first.result.sessions ?? []),
			mode: .merge
		)

		#expect(second.result.sessions?.count == 2)
		#expect(second.addedSessions.isEmpty)
		#expect(second.riskyChanges.contains {
			if case .serverEndpoint = $0 {
				true
			} else {
				false
			}
		} == false)
	}

	@Test("The app's own recovery backup keeps its identities")
	func localRecoveryIsLeftAlone() throws {
		let existing = existingSession()

		let plan = try makePlan(importing: moved(existing, to: "irc.other.test"), over: [existing], source: .localRecovery)

		#expect(plan.result.sessions?.map(\.uniqueIdentifier) == [existing.uniqueIdentifier])
		#expect(plan.riskyChanges.isEmpty)
	}

	private func newDestinations(in plan: SettingsTransferPlan) -> [SettingsRiskyChange] {
		plan.riskyChanges.filter {
			if case .newDestination = $0 {
				true
			} else {
				false
			}
		}
	}

	private func hasEndpointLine(_ plan: SettingsTransferPlan) -> Bool {
		plan.riskyChanges.contains {
			if case .serverEndpoint = $0 {
				true
			} else {
				false
			}
		}
	}

	@Test("A second server the file adds is named, and the unchanged first one is not")
	func addedServerIsNamed() throws {
		let existing = existingSession()
		var imported = existing
		imported.serverList.append(ServerEndpoint(serverAddress: "Backup.example.test", serverPort: 6667))

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.result.sessions?.count == 2)
		#expect(hasEndpointLine(plan) == false)
		#expect(newDestinations(in: plan) == [.newDestination(
			server: "Example",
			destination: .server(.init(host: "Backup.example.test", port: 6667, isEncrypted: false)),
			mode: .merge
		)])
	}

	@Test("A moved first server is named once, and only the other additions get their own line")
	func movedFirstServerIsNotRepeated() throws {
		let existing = existingSession()
		var imported = moved(existing, to: "irc.other.test")
		imported.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(plan.riskyChanges.filter {
			if case .serverEndpoint = $0 {
				true
			} else {
				false
			}
		}.count == 1)
		#expect(newDestinations(in: plan) == [.newDestination(
			server: "Example",
			destination: .server(.init(host: "backup.example.test", port: 6697, isEncrypted: false)),
			mode: .merge
		)])
	}

	@Test("A proxy the file adds is named")
	func newProxyIsNamed() throws {
		var existing = existingSession()
		existing.proxyType = .socks5
		existing.proxyAddress = "proxy.example.test"
		var imported = existing
		imported.proxyAddress = "proxy.other.test"

		let plan = try makePlan(importing: imported, over: [existing])

		#expect(newDestinations(in: plan) == [.newDestination(
			server: "Example", destination: .proxy(host: "proxy.other.test", port: imported.proxyPort), mode: .merge
		)])
	}

	@Test("Restore says the same thing in its own words")
	func restoreCarriesItsMode() throws {
		let existing = existingSession()
		var imported = existing
		imported.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))

		let plan = try makePlan(importing: imported, over: [existing], mode: .restore)

		#expect(newDestinations(in: plan).count == 1)
		#expect(newDestinations(in: plan).allSatisfy {
			if case .newDestination(_, _, .restore) = $0 {
				true
			} else {
				false
			}
		})
	}

	@Test("An import that already made the network names nothing again")
	func importedNetworkIsNotShownTwice() throws {
		let existing = existingSession()
		var imported = existing
		imported.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		let first = try makePlan(importing: imported, over: [existing])

		let second = try SettingsTransferPlan(
			archive: SettingsArchive(values: [:], unset: [], sessions: [imported]),
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: first.result.sessions ?? []),
			mode: .merge
		)

		#expect(newDestinations(in: first).count == 1)
		#expect(newDestinations(in: second).isEmpty)
	}

	@Test("Dropping a server or restoring a backup names no destination")
	func nothingNewNamesNothing() throws {
		var existing = existingSession()
		existing.serverList.append(ServerEndpoint(serverAddress: "backup.example.test", serverPort: 6697))
		var narrowed = existing
		narrowed.serverList.removeLast()
		var widened = existing
		widened.serverList.append(ServerEndpoint(serverAddress: "third.example.test", serverPort: 6697))

		#expect(try newDestinations(in: makePlan(importing: narrowed, over: [existing])).isEmpty)
		#expect(try newDestinations(in: makePlan(importing: widened, over: [existing], source: .localRecovery)).isEmpty)
	}

	private func preview(merge: SettingsTransferPlan?, restore: SettingsTransferPlan?) -> SettingsTransferPreview {
		let empty = SettingsArchive(values: [:], unset: [], sessions: [])
		var plans: [SettingsTransferMode: SettingsTransferPlan] = [:]
		plans[.merge] = merge
		plans[.restore] = restore
		return SettingsTransferPreview(filename: "settings.plist", archive: empty, current: empty, plans: plans)
	}

	@Test("Return applies a Merge with nothing to review")
	func returnMergesQuietFile() throws {
		let existing = existingSession()
		var imported = existing
		imported.nickname = "Renamed"
		let plan = try makePlan(importing: imported, over: [existing])

		#expect(preview(merge: plan, restore: nil).commitIsDefaultAction)
	}

	@Test("Return never applies a Restore, a file with changes to review, or a file that cannot be applied")
	func returnLeavesDecisionsToThePerson() throws {
		let existing = existingSession()
		var imported = existing
		imported.nickname = "Renamed"
		let quiet = try makePlan(importing: imported, over: [existing])
		let risky = try makePlan(importing: moved(existing, to: "irc.other.test"), over: [existing])
		let restore = try makePlan(importing: imported, over: [existing], mode: .restore)

		var restoring = preview(merge: quiet, restore: restore)
		restoring.mode = .restore
		#expect(restoring.commitIsDefaultAction == false)
		#expect(risky.riskyChanges.isEmpty == false)
		#expect(preview(merge: risky, restore: nil).commitIsDefaultAction == false)
		#expect(preview(merge: nil, restore: nil).commitIsDefaultAction == false)
	}

	// MARK: - Settings

	private func settingRisks(
		importing imported: [String: PropertyListValue], over current: [String: PropertyListValue] = [:],
		mode: SettingsTransferMode = .merge
	) throws -> [SettingsRiskyChange] {
		try SettingsTransferPlan(
			archive: SettingsArchive(values: imported, unset: [], sessions: []),
			current: SettingsArchive(values: current, unset: [], sessions: []),
			mode: mode
		).riskyChanges
	}

	private nonisolated struct RiskySetting: CustomTestStringConvertible {
		let name: String
		let risky: PropertyListValue
		let safe: PropertyListValue

		var testDescription: String {
			name
		}
	}

	private nonisolated static let riskySettings = [
		RiskySetting(name: SettingsKeys.Commands.developerMode.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.xdccRequestsAreKnownPeers.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.allowsPrivateNetworkPeers.name, risky: true, safe: false),
		RiskySetting(name: SettingsKeys.FileTransfers.requirePeerCertificate.name, risky: false, safe: true),
		RiskySetting(
			name: SettingsKeys.FileTransfers.requestReplyAction.name,
			risky: .integer(Int(FileTransferRequestBehavior.automaticallyDownload.rawValue)),
			safe: .integer(Int(FileTransferRequestBehavior.openDialog.rawValue))
		),
	]

	@Test("A setting that widens trust is shown when a file brings it in, and only then", arguments: riskySettings)
	private func riskySettingIsShown(_ setting: RiskySetting) throws {
		let risky = [setting.name: setting.risky]
		let safe = [setting.name: setting.safe]

		#expect(try settingRisks(importing: risky, over: safe) == [.setting(name: setting.name)])
		#expect(try settingRisks(importing: safe, over: risky).isEmpty)
		#expect(try settingRisks(importing: risky, over: risky).isEmpty)
	}

	@Test("Every setting with an import risk has a warning for the preview")
	func riskySettingsHaveWarnings() {
		let risky = SettingsKeys.allKeys.filter { $0.importRisk != nil }

		#expect(Set(risky.map(\.name)) == Set(Self.riskySettings.map(\.name)))
		for key in risky {
			#expect(SettingsRiskyChange.setting(name: key.name).previewDescription != key.name)
		}
	}

	@Test("A setting a restored file leaves out is judged by the default it returns to")
	func restoredDefaultIsJudged() throws {
		let key = SettingsKeys.FileTransfers.requirePeerCertificate
		let returnsToRisk = key.defaultValue == false

		let risks = try settingRisks(importing: [:], over: [key.name: .boolean(true)], mode: .restore)
		let expected: [SettingsRiskyChange] = returnsToRisk ? [.setting(name: key.name)] : []
		#expect(risks == expected)
	}

	// MARK: - Rules

	private func rule(_ configure: (inout MessageRule) -> Void = { _ in }) -> MessageRule {
		var rule = MessageRule()
		rule.id = "rule"
		rule.title = "Rule"
		configure(&rule)
		return rule
	}

	private func ruleRisks(importing imported: MessageRule, over existing: MessageRule?) throws -> [SettingsRiskyChange] {
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		let key = SettingsKeys.Rules.messageRules
		if let existing {
			fixture.stores.set([.dictionary(existing.dictionaryValue)], for: key)
		}
		return try SettingsTransferPlan(
			archive: SettingsArchive(values: [key.name: [.dictionary(imported.dictionaryValue)]], unset: [], sessions: []),
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: []),
			mode: .merge
		).riskyChanges
	}

	@Test("A rule that starts hiding messages, or hides different ones, is shown")
	func hidingRuleIsShown() throws {
		let hiding = rule { $0.ignoresContent = true; $0.match = "spam" }
		let shown: [SettingsRiskyChange] = [.messageRuleHides(title: "Rule")]

		#expect(try ruleRisks(importing: hiding, over: nil) == shown)
		#expect(try ruleRisks(importing: hiding, over: rule { $0.match = "spam" }) == shown)
		#expect(try ruleRisks(importing: hiding, over: rule { $0.ignoresContent = true; $0.match = "scam" }) == shown)
		#expect(try ruleRisks(importing: hiding, over: hiding).isEmpty)
	}

	@Test("A rule that forwards somewhere new is shown with the destination")
	func forwardingRuleIsShown() throws {
		let forwarding = rule { $0.forwardDestination = "elsewhere" }

		#expect(try ruleRisks(importing: forwarding, over: nil) == [
			.messageRuleForwards(title: "Rule", destination: "elsewhere"),
		])
		#expect(try ruleRisks(importing: forwarding, over: rule { $0.forwardDestination = "here" }).count == 1)
		#expect(try ruleRisks(importing: forwarding, over: forwarding).isEmpty)
		#expect(try ruleRisks(importing: rule(), over: forwarding).isEmpty)
	}

	@Test("A rule that keeps its effects but answers other messages is shown", arguments: [
		{ $0.senderMatch = "trusted!*@*" },
		{ $0.isLimitedToMyself = true },
		{ $0.ignoresOperators = false },
		{ $0.ageLimit = 60 },
		{ $0.additionalCommands = ["WALLOPS"] },
		{ $0.destination = .specificItems },
		{ $0.limitedChannelIDs = ["channel"] },
		{ $0.limitedSessionIDs = ["session"] },
	] as [@Sendable (inout MessageRule) -> Void])
	func widenedRuleIsShown(_ limit: @Sendable (inout MessageRule) -> Void) throws {
		let imported = rule { $0.ignoresContent = true; $0.action = "/op %n"; $0.forwardDestination = "elsewhere" }
		var limited = imported
		limit(&limited)

		#expect(try ruleRisks(importing: imported, over: limited) == [
			.messageRuleAction(title: "Rule", action: "/op %n"),
			.messageRuleHides(title: "Rule"),
			.messageRuleForwards(title: "Rule", destination: "elsewhere"),
		])
	}
}
