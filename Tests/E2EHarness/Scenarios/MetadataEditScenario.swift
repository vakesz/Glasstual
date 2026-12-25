import ApplicationServices
import Foundation

/// The Profile pane of Server Properties sets the user's own display name and pronouns
/// through `draft/metadata-2`: the server stores it, the pane has nothing left
/// to update, and the member list names the user by it.
struct MetadataEditScenario: Scenario {
	let name = "metadataEdit"
	let budget = Duration.seconds(120)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchRegistered(.metadataEdit)
		try await context.send("/join #e2e")
		try await context.transcript(contains: "E2E_CHANNEL_READY")
		try await context.scriptedEvidence("subscribed=true stored=false")

		try await context.openServerProperties()
		try await context.driver.select(AccessibilityIdentifier.serverPropertiesPane("profile")) {
			try context.driver.window(AccessibilityIdentifier.serverProperties)
		}
		try await context.until("nothing is stored for the profile yet") {
			try context.profileButton(AccessibilityIdentifier.serverProfileClear) == false && context
				.profileButton(AccessibilityIdentifier.serverProfileUpdate) == false
		}
		try await context.driver.fill(
			AccessibilityIdentifier.serverProfileDisplayName, inWindow: AccessibilityIdentifier.serverProperties,
			with: MetadataFixture.displayName
		)
		try await context.driver.fill(
			AccessibilityIdentifier.serverProfilePronouns, inWindow: AccessibilityIdentifier.serverProperties,
			with: MetadataFixture.pronouns
		)
		try await context.driver.button(AccessibilityIdentifier.serverProfileUpdate, inWindow: AccessibilityIdentifier.serverProperties)
		try await context.scriptedEvidence(MetadataFixture.expectedEvidence)
		try await context.until("the pane shows the values the server stored") {
			try context.profileButton(AccessibilityIdentifier.serverProfileClear) == true && context
				.profileButton(AccessibilityIdentifier.serverProfileUpdate) == false
		}
		try await context.close(window: AccessibilityIdentifier.serverProperties)
		try await context.until("the member list names the user by the display name") {
			guard let window = try context.mainWindow(), let list = try context.driver.find(AccessibilityIdentifier.memberList, in: window),
			      let row = try context.driver.find(AccessibilityIdentifier.memberRow("e2euser"), in: list)
			else { return false }
			return try context.driver.string(row, kAXDescriptionAttribute)?.contains(MetadataFixture.displayName) == true
		}
		try await context.quit(peerSeesQuit: true)
	}
}

private extension ScenarioContext {
	/// Whether a button of the Profile pane is enabled, or `nil` while it is not there.
	func profileButton(_ identifier: String) throws -> Bool? {
		try driver.element(identifier, inWindow: AccessibilityIdentifier.serverProperties).map { try driver.isEnabled($0) }
	}
}
