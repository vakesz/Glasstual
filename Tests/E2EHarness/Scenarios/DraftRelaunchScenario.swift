import Foundation

/// Text typed and not sent is in its channel's message field again after a
/// relaunch, and is gone after the relaunch that follows sending it.
struct DraftRelaunchScenario: Scenario {
	let name = "draftRelaunch"
	let budget = Duration.seconds(180)

	func run(_ context: ScenarioContext) async throws {
		let draft = "E2E_UNSENT_DRAFT"
		try await context.launchAgainstPeer(.historyRelaunch, keepsState: true)
		try await context.exchangeChannelMessages(checkingColumns: false)
		try await context.driver.fill(AccessibilityIdentifier.messageInput, with: draft) { try context.mainWindow() }
		try await context.messageInput(holds: draft)
		try await context.quit(peerSeesQuit: true)

		try await context.relaunch(keepsState: true)
		try await context.selectRow("channel", "#e2e")
		try await context.messageInput(holds: draft)
		try await context.confirmMessageInput()
		try await context.quit(peerSeesQuit: false)

		try await context.relaunch()
		try await context.selectRow("channel", "#e2e")
		try await context.transcript(contains: "E2E_TYPED_MESSAGE")
		try await context.messageInput(holds: "")
		try await context.quit(peerSeesQuit: false)
	}
}
