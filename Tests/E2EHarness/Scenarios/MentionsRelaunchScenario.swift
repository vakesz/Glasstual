import ApplicationServices
import Foundation

/// A message that mentions the reader is in the Mentions window after a
/// relaunch, without connecting, and clearing the window is kept as well.
struct MentionsRelaunchScenario: Scenario {
	let name = "mentionsRelaunch"
	let budget = Duration.seconds(180)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchRegistered(.mentionsRelaunch, keepsState: true)
		try await context.openMentions()
		try await context.requireMentions(false)
		try await context.close(window: AccessibilityIdentifier.mentionsWindow)
		try await context.send("/join #e2e")
		try await context.transcript(contains: MentionFixture.mention)
		try await context.quit(peerSeesQuit: true)

		try await context.relaunch(keepsState: true)
		try await context.server(SidebarRowState.disconnected.rawValue)
		try await context.openMentions()
		try await context.requireMentions(true)
		try await context.driver.button(AccessibilityIdentifier.mentionsClear, inWindow: AccessibilityIdentifier.mentionsWindow)
		try await context.driver.button(AccessibilityIdentifier.mentionsClearConfirm)
		try await context.requireMentions(false)
		try await context.quit(peerSeesQuit: false)

		try await context.relaunch()
		try await context.server(SidebarRowState.disconnected.rawValue)
		try await context.openMentions()
		try await context.requireMentions(false)
		try await context.quit(peerSeesQuit: false)
	}
}

private extension ScenarioContext {
	/// Chooses Window > Mentions and waits for its window.
	func openMentions() async throws {
		try await driver.menu("mentions")
		try await until("Mentions window") { try driver.window(AccessibilityIdentifier.mentionsWindow) != nil }
	}

	/// Waits until the window lists something, or nothing: Clear is enabled
	/// only when there is a mention to clear.
	func requireMentions(_ exist: Bool) async throws {
		try await until(exist ? "Mentions lists a message" : "Mentions is empty") {
			guard let clear = try driver.element(AccessibilityIdentifier.mentionsClear, inWindow: AccessibilityIdentifier.mentionsWindow)
			else { return false }
			return try driver.isEnabled(clear) == exist
		}
	}
}
