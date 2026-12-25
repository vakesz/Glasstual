import Foundation

/// Messages exchanged in one launch are in the channel's transcript after a
/// relaunch, read back from the stored history without connecting. A reaction
/// is still on its message, and one that was taken back does not return.
struct HistoryRelaunchScenario: Scenario {
	let name = "historyRelaunch"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchAgainstPeer(.historyRelaunch, keepsState: true)
		try await context.exchangeChannelMessages(checkingColumns: false)
		try await context.requireReactions()
		try await context.quit(peerSeesQuit: true)
		try context.requireChannelExchange()

		try await context.relaunch()
		try await context.selectRow("channel", "#e2e")
		try await context.until("#e2e is not joined after the relaunch") {
			try context.rowState("channel", "#e2e") == SidebarRowState.notJoined.rawValue
		}
		for marker in ["E2E_TYPED_MESSAGE", "E2E_SERVER_REPLY", "E2E_REPLY_ACK"] {
			try await context.transcript(contains: marker)
		}
		try await context.requireReactions()
		try await context.quit(peerSeesQuit: false)
	}
}

private extension ScenarioContext {
	/// The transcript shows the kept reaction and not the withdrawn one.
	func requireReactions() async throws {
		try await transcript(contains: FixtureProtocol.keptReaction)
		guard try transcriptContains(FixtureProtocol.withdrawnReaction) == false else {
			throw HarnessFailure.assertion("A withdrawn reaction is on its message")
		}
	}
}
