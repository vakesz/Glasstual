import ApplicationServices
import Foundation

/// First launch: the welcome flow sets up the identity and a custom loopback
/// server, the new network registers, and a relaunch neither shows the flow
/// again nor connects by itself.
struct OnboardingFinishScenario: Scenario {
	let name = "onboardingFinish"
	let budget = Duration.seconds(180)
	/// The custom server is named after its address.
	private let network = "127.0.0.1"

	func run(_ context: ScenarioContext) async throws {
		let peer = try await context.startPeer(.onboardingFinish)
		try await context.launch(seed: Seed.onboarding(corpora: context.corpora), keepsState: true)
		try await context.completeIdentityStep()
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("interaction")
		try await context.driver.button(
			AccessibilityIdentifier.onboardingInteractionDialogs,
			inWindow: AccessibilityIdentifier.onboardingWindow
		)
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("notifications")
		/* Continue here asks macOS for notification permission, and Finish
		 waits for the answer: a system prompt the harness must not answer for
		 the person. Skip leaves the permission alone. */
		try await context.driver.button(AccessibilityIdentifier.onboardingSkip, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.onboardingStep("network")
		try await context.fillCustomServer(port: peer.port)
		try await context.driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await context.finishOnboarding()

		try await context.server(SidebarRowState.disconnected.rawValue, network: network)
		try await context.connect()
		try await context.awaitRegistered(network: network)
		try await context.requireIdentityInSettings()
		try await context.quit(peerSeesQuit: true)
		try context.requireStandardRegistration(attempt: 1)

		try await context.relaunch()
		try await context.server(SidebarRowState.disconnected.rawValue, network: network)
		try await context.requireIdentityInSettings()
		try context.requireOnboardingDismissed()
		try await context.quit(peerSeesQuit: false)
		guard peer.evidence.connections == 1 else {
			throw HarnessFailure.assertion("The relaunch connected to the onboarded network by itself")
		}
	}
}

extension ScenarioContext {
	/// Waits for the welcome window's step `name`.
	func onboardingStep(_ name: String) async throws {
		try await until("onboarding step \(name)") {
			try driver.element(AccessibilityIdentifier.onboardingStep(name), inWindow: AccessibilityIdentifier.onboardingWindow) != nil
		}
	}

	/// Fills the identity step with the synthetic identity and continues to
	/// the appearance step.
	func completeIdentityStep() async throws {
		try await onboardingStep("identity")
		try await driver.fill(
			AccessibilityIdentifier.onboardingNickname,
			inWindow: AccessibilityIdentifier.onboardingWindow,
			with: "e2euser"
		)
		try await driver.fill(
			AccessibilityIdentifier.onboardingRealName,
			inWindow: AccessibilityIdentifier.onboardingWindow,
			with: "Synthetic E2E User"
		)
		try await driver.fill(
			AccessibilityIdentifier.onboardingAlternateNickname,
			inWindow: AccessibilityIdentifier.onboardingWindow,
			with: "e2ealternate"
		)
		try await driver.button(AccessibilityIdentifier.onboardingContinue, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await onboardingStep("appearance")
	}

	/// On the network step: a custom server at `127.0.0.1:port`, without TLS and
	/// not connected to when the flow finishes. The network is named after the
	/// address.
	func fillCustomServer(port: UInt16) async throws {
		try await driver.select(AccessibilityIdentifier.networkPickerCustomServer) {
			try self.driver.element(AccessibilityIdentifier.networkPickerList, inWindow: AccessibilityIdentifier.onboardingWindow)
		}
		try await driver.fill(AccessibilityIdentifier.networkAddress, inWindow: AccessibilityIdentifier.onboardingWindow, with: "127.0.0.1")
		try await driver.fill(AccessibilityIdentifier.networkPort, inWindow: AccessibilityIdentifier.onboardingWindow, with: String(port))
		try await driver.toggle(AccessibilityIdentifier.onboardingNetworkTLS, inWindow: AccessibilityIdentifier.onboardingWindow, to: false)
		try await driver.toggle(
			AccessibilityIdentifier.onboardingConnectWhenFinished,
			inWindow: AccessibilityIdentifier.onboardingWindow,
			to: false
		)
	}

	/// On the summary step: checks the summary names the nickname, presses
	/// Finish and waits for the main window to replace the welcome window.
	func finishOnboarding() async throws {
		try await onboardingStep("summary")
		try await until("summary names the synthetic nickname") {
			guard let summary = try driver.element(
				AccessibilityIdentifier.onboardingSummary,
				inWindow: AccessibilityIdentifier.onboardingWindow
			) else {
				return false
			}
			let text = try [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
				.compactMap { try driver.string(summary, $0) }.joined(separator: "\n")
			return text.contains("e2euser")
		}
		try await driver.button(AccessibilityIdentifier.onboardingFinish, inWindow: AccessibilityIdentifier.onboardingWindow)
		try await until("welcome window closes and the main window is up") {
			try driver.window(AccessibilityIdentifier.onboardingWindow) == nil && driver.window(AccessibilityIdentifier.mainWindow) != nil
		}
	}

	/// The identity the flow set is what Settings shows.
	func requireIdentityInSettings() async throws {
		try requireOnboardingDismissed()
		try await openSettings()
		try await selectSettingsPage("defaultIdentity")
		try await until("Settings shows the synthetic identity") {
			guard let nickname = try driver.element(
				AccessibilityIdentifier.settingsField(SettingsKey.nickname),
				inWindow: AccessibilityIdentifier.settingsWindow
			),
				let realName = try driver.element(
					AccessibilityIdentifier.settingsField(SettingsKey.realName),
					inWindow: AccessibilityIdentifier.settingsWindow
				)
			else { return false }
			return try driver.value(nickname) == "e2euser" && driver.value(realName) == "Synthetic E2E User"
		}
		try await close(window: AccessibilityIdentifier.settingsWindow)
		try requireOnboardingDismissed()
	}

	func requireOnboardingDismissed() throws {
		guard try driver.window(AccessibilityIdentifier.onboardingWindow) == nil else {
			throw HarnessFailure.assertion("Completed onboarding was presented again")
		}
	}
}
