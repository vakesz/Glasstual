import ApplicationServices
import Foundation

/// A channel muted from its sidebar row shows the bell, is still muted after a
/// relaunch, and loses the bell when it is unmuted.
struct MuteConversationScenario: Scenario {
	let name = "muteConversation"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchAgainstPeer(.historyRelaunch, keepsState: true)
		try await context.exchangeChannelMessages(checkingColumns: false)
		guard try context.mutedBell("channel", "#e2e") == nil else {
			throw HarnessFailure.assertion("The channel shows the bell before it was muted")
		}

		try await context.openSidebarMenu("channel", "#e2e")
		try await context.driver.press("the row's menu offers to mute the channel") {
			guard let sidebar = try context.sidebar() else { return nil }
			return try context.driver.find(AccessibilityIdentifier.menu("muteUntilTurnedOff"), in: sidebar)
		}
		try await context.until("the channel's row shows the bell") {
			try context.mutedBell("channel", "#e2e") != nil
		}
		try await context.quit(peerSeesQuit: true)

		try await context.relaunch()
		try await context.selectRow("channel", "#e2e")
		try await context.until("the channel is still muted after the relaunch") {
			try context.mutedBell("channel", "#e2e") != nil
		}
		try await context.driver.menu("unmuteConversation")
		try await context.until("unmuting takes the bell away") {
			try context.rowState("channel", "#e2e") != nil && context.mutedBell("channel", "#e2e") == nil
		}
		try await context.quit(peerSeesQuit: false)
	}
}

extension ScenarioContext {
	/// Opens the context menu of a sidebar row.
	func openSidebarMenu(_ kind: String, _ name: String) async throws {
		let identifier = AccessibilityIdentifier.sidebarRow(kind, name)
		let row = try await until("sidebar row \(identifier)") { () throws -> AXUIElement? in
			try sidebar().flatMap { try driver.find(identifier, in: $0) }
		}
		try driver.showMenu(row)
	}

	/// The bell on a sidebar row, while its conversation is muted.
	func mutedBell(_ kind: String, _ name: String) throws -> AXUIElement? {
		guard let sidebar = try sidebar(),
		      let row = try driver.find(AccessibilityIdentifier.sidebarRow(kind, name), in: sidebar) else { return nil }
		return try driver.find(AccessibilityIdentifier.sidebarRowMuted, in: row)
	}
}
