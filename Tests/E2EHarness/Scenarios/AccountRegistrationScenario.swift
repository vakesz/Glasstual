import ApplicationServices
import Foundation

/// Register Account against `draft/account-registration`: the form sends
/// `REGISTER`, the server asks for a code, the code step sends `VERIFY`, and
/// the sheet ends on the verified account.
struct AccountRegistrationScenario: Scenario {
	let name = "accountRegistration"
	let budget = Duration.seconds(120)

	func run(_ context: ScenarioContext) async throws {
		let fixture = AccountRegistrationFixture.self
		try await context.launchRegistered(.accountRegistration)

		try await context.driver.menu("registerAccount")
		try await context.fillSheetField(AccessibilityIdentifier.accountRegistrationAccount, with: fixture.account)
		try await context.fillSheetField(AccessibilityIdentifier.accountRegistrationEmail, with: fixture.email)
		try await context.fillSheetField(AccessibilityIdentifier.accountRegistrationPassword, with: fixture.password, secure: true)
		try await context.fillSheetField(AccessibilityIdentifier.accountRegistrationPasswordVerify, with: fixture.password, secure: true)
		try await context.driver.button(AccessibilityIdentifier.accountRegistrationSubmit)
		try await context.scriptedEvidence("register=true verified=false")

		try await context.fillSheetField(AccessibilityIdentifier.accountRegistrationCode, with: fixture.code)
		try await context.driver.button(AccessibilityIdentifier.accountRegistrationSubmit)
		try await context.until("the sheet shows the verified account") {
			try context.driver.anywhere(AccessibilityIdentifier.accountRegistrationSuccess) != nil
		}
		try await context.scriptedEvidence(fixture.expectedEvidence)
		try await context.driver.button(AccessibilityIdentifier.accountRegistrationSubmit)
		try await context.until("Done closes the sheet") {
			try context.driver.anywhere(AccessibilityIdentifier.accountRegistrationSubmit) == nil
		}
		try await context.quit(peerSeesQuit: true)
	}
}

extension ScenarioContext {
	/// Enters `text` in a field of whichever sheet or window holds it.
	func fillSheetField(_ identifier: String, with text: String, secure: Bool = false) async throws {
		try await driver.fill(identifier, with: text, secure: secure) { try self.driver.anywhere(identifier) }
	}
}
