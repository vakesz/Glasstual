import Foundation

/// The welcome flow's interaction step: choosing the conversation style is
/// stored, and from then on Server Properties opens as a command in the
/// message field instead of a window.
struct OnboardingInteractionStyleScenario: Scenario {
	let name = "onboardingInteractionStyle"
	let budget = Duration.seconds(150)
	/// The custom server is named after its address.
	private let network = "127.0.0.1"

	func run(_ context: ScenarioContext) async throws {
		try await context.launch(seed: Seed.onboarding(corpora: context.corpora))
		try await context.completeIdentityStep()
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("interaction")
		try await context.driver.button(
			AccessibilityIdentifier.onboardingInteractionConversation,
			inWindow: AccessibilityIdentifier.onboardingWindow
		)
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("notifications")
		try await context.driver.button(AccessibilityIdentifier.onboardingSkip, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("network")
		// Nothing connects in this scenario, so no peer listens on the port.
		try await context.fillCustomServer(port: 6667)
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.finishOnboarding()
		try await context.storedSetting(SettingsKey.interactionStyle, "is the conversation style") {
			($0 as? NSNumber)?.intValue == 1
		}

		try await context.server(SidebarRowState.disconnected.rawValue, network: network)
		try await context.selectRow("server", network)
		try await context.driver.menu("serverProperties")
		try await context.until("Server Properties opens as a command in the message field") {
			try context.messageInput().flatMap { try context.driver.value($0) } == "/serverconfig "
		}
		guard try context.driver.window(AccessibilityIdentifier.serverProperties) == nil else {
			throw HarnessFailure.assertion("Server Properties opened a window with the conversation style chosen")
		}
		try await context.quit(peerSeesQuit: false)
	}
}
