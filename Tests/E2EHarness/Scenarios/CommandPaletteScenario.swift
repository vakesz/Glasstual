import ApplicationServices
import Foundation

/// Go > Command Palette runs a menu command, opens a Settings page and puts a
/// slash command in the message field without sending it. Each choice closes
/// the palette.
struct CommandPaletteScenario: Scenario {
	let name = "commandPalette"
	let budget = Duration.seconds(120)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchRegistered(.registration)
		try await context.selectRow("server", ScenarioContext.network)

		try await context.chooseFromPalette("menu.addressBook", searchingFor: "people")
		try await context.until("People window") { try context.driver.window(AccessibilityIdentifier.addressBookWindow) != nil }
		try await context.close(window: AccessibilityIdentifier.addressBookWindow)

		try await context.chooseFromPalette("settings.notifications", searchingFor: "notifications")
		try await context.until("Settings window") { try context.driver.window(AccessibilityIdentifier.settingsWindow) != nil }
		try await context.close(window: AccessibilityIdentifier.settingsWindow)

		try await context.chooseFromPalette("slash.topic", searchingFor: "/topic")
		try await context.until("the message field holds the command") {
			guard let input = try context.messageInput() else { return false }
			return try context.driver.value(input) == "/topic "
		}
		/* The peer refuses a line it does not expect, so a clean end says the
		 command was not sent. */
		try await context.disconnect()
		try await context.quit(peerSeesQuit: false)
	}
}

private extension ScenarioContext {
	/// Opens the palette, searches for `query`, presses the row of `entry` and
	/// waits for the palette to close.
	func chooseFromPalette(_ entry: String, searchingFor query: String) async throws {
		try await driver.menu("commandPalette")
		try await until("command palette") { try driver.window(AccessibilityIdentifier.commandPaletteWindow) != nil }
		try await driver.fill(
			AccessibilityIdentifier.commandPaletteField, inWindow: AccessibilityIdentifier.commandPaletteWindow, with: query
		)
		let row = AccessibilityIdentifier.commandPaletteRow(entry)
		try await driver.press("command palette row \(entry)") {
			guard let window = try driver.window(AccessibilityIdentifier.commandPaletteWindow) else { return nil }
			return try driver.all(withPrefix: row, in: window).first { $0.0 == row }?.1
		}
		try await until("command palette closes") { try driver.window(AccessibilityIdentifier.commandPaletteWindow) == nil }
	}
}
