import ApplicationServices
import Foundation

/// Steps several scenarios share. Each finds what it needs by identifier and
/// waits through `until`.
extension ScenarioContext {
	/// The network name the seeded session goes by.
	static let network = "E2E"

	/// Starts the peer for `mode` and launches the application seeded with one
	/// network pointing at it.
	@discardableResult
	func launchAgainstPeer(
		_ mode: FixtureMode,
		passiveDCC: Bool = false,
		keepsState: Bool = false
	) async throws -> LoopbackPeer {
		let peer = try await startPeer(mode, passiveDCC: passiveDCC)
		let seed = try Seed.connection(
			corpora: corpora,
			port: peer.port,
			secured: mode.secured,
			validatesCertificate: mode.saslConsent == nil,
			webSocketPath: mode.webSocket ? WebSocketFixture.path : nil
		)
		try await launch(seed: seed, keepsState: keepsState)
		return peer
	}

	/// ``launchAgainstPeer(_:passiveDCC:keepsState:)``, then connects and waits
	/// for registration to finish.
	@discardableResult
	func launchRegistered(
		_ mode: FixtureMode,
		passiveDCC: Bool = false,
		keepsState: Bool = false
	) async throws -> LoopbackPeer {
		let peer = try await launchAgainstPeer(mode, passiveDCC: passiveDCC, keepsState: keepsState)
		try await server(SidebarRowState.disconnected.rawValue)
		try await connect()
		try await awaitRegistered()
		return peer
	}

	/// Launches again against what the previous launch kept, and waits for the
	/// main window. ``quit(peerSeesQuit:)`` has already required that launch to
	/// exit cleanly. `keepsState` marks a launch that is itself relaunched.
	func relaunch(keepsState: Bool = false) async throws {
		try await launch(seed: nil, keepsState: keepsState)
		try await until("main window after relaunch") { try mainWindow() != nil }
	}

	// MARK: - Main window

	func mainWindow() throws -> AXUIElement? {
		try driver.window(AccessibilityIdentifier.mainWindow)
	}

	func sidebar() throws -> AXUIElement? {
		guard let window = try mainWindow() else { return nil }
		return try driver.find(AccessibilityIdentifier.sidebar, in: window)
	}

	/// A sidebar row's state: `connected`, `disconnected`, `joined` or `not-joined`.
	func rowState(_ kind: String, _ name: String) throws -> String? {
		guard let sidebar = try sidebar(), let row = try driver.find(AccessibilityIdentifier.sidebarRow(kind, name), in: sidebar) else {
			return nil
		}
		return try driver.value(row)
	}

	/// Waits until the server's sidebar row reports `state`.
	func server(_ state: String, network: String = ScenarioContext.network, timeout: Duration = .seconds(20)) async throws {
		try await until("server \(network) is \(state)", timeout: timeout) {
			try rowState("server", network) == state
		}
	}

	/// Selects a sidebar row and waits until it is selected.
	func selectRow(_ kind: String, _ name: String) async throws {
		try await driver.select(AccessibilityIdentifier.sidebarRow(kind, name)) { try self.sidebar() }
	}

	/// Whether the sidebar row is the selected one.
	func isSelected(_ kind: String, _ name: String) throws -> Bool {
		guard let sidebar = try sidebar(), let row = try driver.row(containing: AccessibilityIdentifier.sidebarRow(kind, name), in: sidebar)
		else { return false }
		return try driver.bool(row, kAXSelectedAttribute) == true
	}

	/// Waits until the end of the selected conversation's transcript contains
	/// `marker` `occurrences` times. Only the last 30,000 characters are read:
	/// what a scenario waits for has just arrived.
	func transcript(contains marker: String, occurrences: Int = 1, timeout: Duration = .seconds(20)) async throws {
		try await until("transcript shows \(marker)", timeout: timeout) {
			guard let window = try mainWindow(), let transcript = try driver.find(AccessibilityIdentifier.transcript, in: window),
			      let text = try driver.tail(of: transcript, length: 30000)
			else { return false }
			return text.components(separatedBy: marker).count - 1 >= occurrences
		}
	}

	/// The message editor of the main window.
	func messageInput() throws -> AXUIElement? {
		try mainWindow().flatMap { try driver.find(AccessibilityIdentifier.messageInput, in: $0) }
	}

	/** Enters `text` in the message editor and sends it with the editor's
	 Confirm action, which is what Return does. Both go through
	 Accessibility, so sending does not depend on which application has the
	 keyboard. */
	func send(_ text: String) async throws {
		try await until("the message editor is empty") {
			guard let input = try messageInput() else { return false }
			guard try driver.value(input)?.isEmpty ?? true else {
				throw HarnessFailure.assertion("The message editor was not empty before entering text")
			}
			return true
		}
		try await driver.fill(AccessibilityIdentifier.messageInput, with: text) { try self.mainWindow() }
		try await confirmMessageInput()
	}

	/// Sends what the message editor holds and waits until it is empty.
	func confirmMessageInput() async throws {
		try await until("message editor confirms") {
			guard let input = try messageInput() else { return false }
			try driver.perform(kAXConfirmAction, on: input)
			return true
		}
		try await until("message editor clears after sending") {
			guard let input = try messageInput() else { return false }
			return try driver.value(input)?.isEmpty ?? true
		}
	}

	/// Waits until the message editor holds exactly `text`.
	func messageInput(holds text: String) async throws {
		try await until("the message editor holds \(text.isEmpty ? "nothing" : text)") {
			guard let input = try messageInput() else { return false }
			return try driver.value(input) ?? "" == text
		}
	}

	// MARK: - Connection

	/// Chooses Server > Connect.
	func connect() async throws {
		try await driver.menu("connect")
	}

	/// Answers the certificate trust sheet: Continue or Cancel.
	func answerCertificate(continue accept: Bool) async throws {
		let button = accept ? AccessibilityIdentifier.alertDefaultButton(AccessibilityIdentifier.certificateTrust) : AccessibilityIdentifier
			.alertAlternateButton(AccessibilityIdentifier.certificateTrust)
		try await driver.press("certificate trust sheet, \(accept ? "Continue" : "Cancel")") {
			try (driver.window(AccessibilityIdentifier.certificateTrust) ?? driver.anywhere(AccessibilityIdentifier.certificateTrust))
				.flatMap { try driver.find(button, in: $0) }
		}
	}

	/// Presses a button of the alert identified `alert`, whether it is a window
	/// of its own or a sheet on one.
	func answerAlert(_ alert: String, with button: String) async throws {
		try await driver.press("alert \(alert), \(button)") {
			try (driver.window(alert) ?? driver.anywhere(alert)).flatMap { try driver.find(button, in: $0) }
				?? driver.anywhere(button)
		}
	}

	/** Puts the text cursor on `marker` in the selected conversation's
	 transcript and opens the context menu there, as a keyboard reader does.
	 Returns the transcript, which holds the open menu. */
	func openTranscriptMenu(at marker: String) async throws -> AXUIElement {
		let transcript = try await until("the transcript shows \(marker) to select") { () throws -> AXUIElement? in
			guard let window = try mainWindow(), let transcript = try driver.find(AccessibilityIdentifier.transcript, in: window),
			      let text = try driver.value(transcript)
			else { return nil }
			let range = (text as NSString).range(of: marker)
			guard range.location != NSNotFound else { return nil }
			try driver.select(range, in: transcript)
			return try driver.selectedRange(in: transcript) == range ? transcript : nil
		}
		try driver.showMenu(transcript)
		return transcript
	}

	/// Everything the main window's transcript draws, oldest line first.
	func transcriptText() throws -> String? {
		guard let window = try mainWindow(),
		      let transcript = try driver.find(AccessibilityIdentifier.transcript, in: window) else { return nil }
		return try driver.value(transcript)
	}

	/// Whether the selected conversation's transcript contains `marker`.
	func transcriptContains(_ marker: String) throws -> Bool {
		try transcriptText()?.contains(marker) ?? false
	}

	/// What the scripted fixture has seen, which has to become `expected`.
	func scriptedEvidence(_ expected: String) async throws {
		let peer = try requirePeer
		try await until("the peer saw \(expected)") { peer.evidence.scripted == expected }
	}

	/// Waits for registration to finish: the welcome notice in the transcript,
	/// the server row connected and the peer's PING answered.
	func awaitRegistered(network: String = ScenarioContext.network) async throws {
		let peer = try requirePeer
		try await transcript(contains: "E2E_TRANSCRIPT_READY")
		try await server(SidebarRowState.connected.rawValue, network: network)
		try await until("peer received PONG") { peer.evidence.pongSeen }
	}

	/// Chooses Disconnect and requires the server row to read disconnected and
	/// the peer to see `QUIT` and a clean close within five seconds.
	func disconnect() async throws {
		let peer = try requirePeer
		try await driver.menu("disconnect")
		try await until("Disconnect closes the connection", timeout: .seconds(5)) {
			try rowState("server", ScenarioContext.network) == SidebarRowState.disconnected.rawValue && peer.evidence.complete
		}
	}

	/// Quits, requiring a clean exit within five seconds and, when `peerSeesQuit`,
	/// the peer's view of `QUIT` and a clean close within the same five seconds.
	func quit(peerSeesQuit: Bool) async throws {
		let launch = try current
		try await launch.quit()
		if peerSeesQuit {
			let peer = try requirePeer
			try await Wait.until("peer saw QUIT and EOF", timeout: .seconds(1)) {
				try peer.check()
				return peer.evidence.complete && peer.evidence.quitSeen
			}
		}
	}

	/// The application is still the one process this scenario launched.
	func requireSameProcess() throws {
		let launch = try current
		guard launches.count == 1, launch.isRunning else {
			throw HarnessFailure.assertion("Reconnecting did not keep the application process (\(launch.exitDescription))")
		}
	}

	/// The registration lines the peer saw on `attempt`, which have to be the
	/// standard four.
	func requireStandardRegistration(attempt: Int) throws {
		let expected = "CAP LS 302; NICK e2euser; USER e2euser 0 * :Synthetic E2E User; CAP END"
		guard try requirePeer.evidence.registrations[attempt] == expected else {
			throw HarnessFailure.assertion("Registration attempt \(attempt) did not send the standard lines")
		}
	}

	// MARK: - Windows

	/// Chooses Settings and returns once the Settings window is up.
	func openSettings() async throws {
		try await driver.menu("settings")
		try await until("Settings window") { try driver.window(AccessibilityIdentifier.settingsWindow) != nil }
	}

	/// Selects a Settings page, by `SettingsPane` raw value.
	func selectSettingsPage(_ pane: String) async throws {
		try await driver.select(AccessibilityIdentifier.settingsPage(pane)) {
			try self.driver.element(AccessibilityIdentifier.settingsSidebar, inWindow: AccessibilityIdentifier.settingsWindow)
		}
	}

	/** Opens the menu or pop-up button `menu` in the window `window` and
	 presses its item `item`. The menu runs its own tracking loop, so the press
	 that opens it does not wait for an answer; the item is pressed once the
	 open menu lists it. A menu that is slow to list it is given time before a
	 second press, which would close it. */
	func choose(_ item: String, fromMenu menu: String, inWindow window: String) async throws {
		var opening = RetryInterval(.seconds(2))
		try await until("choose \(item) from \(menu)") {
			guard let button = try driver.element(menu, inWindow: window) else { return false }
			if let entry = try driver.find(item, in: button) {
				try driver.press(entry)
				return true
			}
			if opening.isDue() {
				try driver.showMenu(button, action: kAXPressAction)
			}
			return false
		}
	}

	/// Waits until the run's stored setting `key` satisfies `condition`. The
	/// suite is read through `defaults`, a process of its own, so no
	/// Accessibility change wakes this wait.
	func storedSetting(
		_ key: String,
		_ description: String,
		timeout: Duration = .seconds(10),
		_ condition: (Any?) -> Bool
	) async throws {
		try await Wait.until("stored \(key) \(description)", timeout: timeout) {
			await condition(sandbox.storedSettings()[key])
		}
	}

	/// The close button in `window`'s title bar.
	private func closeButton(of window: AXUIElement) throws -> AXUIElement? {
		guard let button = try driver.attribute(window, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID()
		else { return nil }
		return unsafeDowncast(button, to: AXUIElement.self)
	}

	/// Pushes the close button of the window identified `identifier`, without
	/// waiting for the window to go.
	func pressCloseButton(of identifier: String) async throws {
		try await until("press the close button of \(identifier)") {
			guard let button = try driver.window(identifier).flatMap({ try closeButton(of: $0) }) else { return false }
			try driver.press(button)
			return true
		}
	}

	// MARK: - Server Properties

	/// Chooses Server > Server Properties and waits for its window.
	func openServerProperties() async throws {
		try await driver.menu("serverProperties")
		try await until("Server Properties window") { try driver.window(AccessibilityIdentifier.serverProperties) != nil }
	}

	/// Waits until the Server Properties window has, or has not, anything to
	/// revert: what its subtitle calls Edited.
	func requireServerPropertiesEdited(_ edited: Bool) async throws {
		try await until(edited ? "Server Properties has unsaved edits" : "Server Properties has nothing unsaved") {
			guard let revert = try driver.element(
				AccessibilityIdentifier.serverPropertiesRevert,
				inWindow: AccessibilityIdentifier.serverProperties
			) else {
				return false
			}
			return try driver.isEnabled(revert) == edited
		}
	}

	/// Presses `button` of the Save, Don't Save and Cancel sheet closing an
	/// edited Server Properties window asks.
	func answerCloseReview(_ button: String) async throws {
		try await driver.press("close review, \(button)") {
			try driver.window(AccessibilityIdentifier.serverPropertiesCloseReview).flatMap { try driver.find(button, in: $0) }
		}
		try await until("close review goes") { try driver.window(AccessibilityIdentifier.serverPropertiesCloseReview) == nil }
	}

	/// Closes the window identified `identifier` with its close button.
	func close(window identifier: String) async throws {
		try await until("close \(identifier)") {
			guard let window = try driver.window(identifier) else { return true }
			guard let button = try closeButton(of: window) else { return false }
			try driver.press(button)
			return try driver.window(identifier) == nil
		}
	}
}
