import ApplicationServices
import Foundation

/// Window > People opens the server's address book in a window of its own,
/// an ignore entry added there is saved at once, and a relaunch lists it.
struct PeopleWindowScenario: Scenario {
	let name = "peopleWindow"
	let budget = Duration.seconds(150)
	private let hostmask = "e2etroll!*@*"

	func run(_ context: ScenarioContext) async throws {
		try await context.launchAgainstPeer(.registration, keepsState: true)
		try await context.server(SidebarRowState.disconnected.rawValue)
		try await context.openPeople()
		try await context.choose(
			AccessibilityIdentifier.addressBookAddIgnore,
			fromMenu: AccessibilityIdentifier.addressBookAdd,
			inWindow: AccessibilityIdentifier.addressBookWindow
		)
		try await context.driver.fill(
			AccessibilityIdentifier.addressBookEntryHostmask,
			inWindow: AccessibilityIdentifier.addressBookWindow,
			with: hostmask
		)
		try await context.driver.button(AccessibilityIdentifier.addressBookEntrySave, inWindow: AccessibilityIdentifier.addressBookWindow)
		try await context.requirePeopleEntry(hostmask)
		try await context.storedSetting(SettingsKey.serverSessions, "holds the ignore entry") { value in
			guard let value else { return false }
			return String(describing: value).contains(hostmask)
		}
		try await context.close(window: AccessibilityIdentifier.addressBookWindow)
		try await context.quit(peerSeesQuit: false)

		try await context.relaunch()
		try await context.server(SidebarRowState.disconnected.rawValue)
		try await context.selectRow("server", ScenarioContext.network)
		try await context.openPeople()
		try await context.requirePeopleEntry(hostmask)
		try await context.quit(peerSeesQuit: false)
	}
}

private extension ScenarioContext {
	/// Chooses Window > People and waits for its window.
	func openPeople() async throws {
		try await driver.menu("addressBook")
		try await until("People window") { try driver.window(AccessibilityIdentifier.addressBookWindow) != nil }
	}

	/// Waits until the People list shows the entry for `hostmask`.
	func requirePeopleEntry(_ hostmask: String) async throws {
		try await until("People lists \(hostmask)") {
			guard let list = try driver
				.element(AccessibilityIdentifier.addressBookList, inWindow: AccessibilityIdentifier.addressBookWindow)
			else {
				return false
			}
			return try driver.find(AccessibilityIdentifier.addressBookEntry(hostmask), in: list) != nil
		}
	}
}
