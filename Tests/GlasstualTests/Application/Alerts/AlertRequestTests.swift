// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Records what it was asked to show and answers with a scripted response, so
/// the suppression policy around presentation can be exercised without a
/// window server.
@MainActor
private final class RecordingAlertPresenter: AlertPresenter {
	private(set) var requests: [AlertRequest] = []
	private(set) var presentations: [AlertPresentation] = []
	let result: AlertPresenterResult

	init(response: AlertResponse = .default, suppressionChecked: Bool = false) {
		result = AlertPresenterResult(response: response, suppressionChecked: suppressionChecked)
	}

	func present(_ request: AlertRequest, in presentation: AlertPresentation) async -> AlertPresenterResult {
		requests.append(request)
		presentations.append(presentation)
		return result
	}
}

@Suite("Alert requests")
@MainActor
struct AlertRequestTests {
	/// Every test uses its own key, because a suppressed key is written to the
	/// scratch defaults suite the scheme points the tests at.
	private static func uniqueKey() -> String {
		"AlertRequestTests \(UUID().uuidString)"
	}

	private static func recorded(_ baseKey: String) -> AlertResponse? {
		AlertSuppression.recordedResponse(fullKey: AlertSuppression.suppressionKey(withBase: baseKey))
	}

	private func ask(
		_ request: AlertRequest,
		on presentation: AlertPresentation = .anyVisibleWindow,
		using presenter: RecordingAlertPresenter
	) async -> AlertOutcome {
		await PromptRouter(registry: PendingPromptRegistry(), dialogs: presenter)
			.ask(request, on: presentation).outcome
	}

	/** Escape has to answer every alert, and Return must never be the button
	 that destroys something. */
	@Test("Every alert has a way out, and a destructive alert has no default button")
	func keyboardAnswersAreSafe() {
		let twoButtons = AlertRequest(
			title: "Title", body: "Body", defaultButton: "OK", alternateButton: "Cancel"
		)
		#expect(twoButtons.escapeButton == .alternate)
		#expect(twoButtons.returnButton == .default)

		/* The only button of a notice answers both keys. */
		let oneButton = AlertRequest(title: "Title", body: "Body", defaultButton: "OK")
		#expect(oneButton.escapeButton == .default)
		#expect(oneButton.returnButton == .default)

		/* The third button is the way out where the second one acts. */
		let namedCancel = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Use Existing",
			alternateButton: "Cancel", otherButton: "Create New", cancelButton: .alternate
		)
		#expect(namedCancel.escapeButton == .alternate)

		let destructive = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Delete",
			alternateButton: "Cancel", destructiveButton: .default
		)
		/* Cancel answers Escape; it is not also made the default, so Escape
		 keeps working and the reader has to choose. */
		#expect(destructive.escapeButton == .alternate)
		#expect(destructive.returnButton == nil)

		/* Nothing safe to fall back to means nothing is defaulted. */
		let unavoidable = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Delete", destructiveButton: .default
		)
		#expect(unavoidable.returnButton == nil)
		#expect(unavoidable.escapeButton == .default)
	}

	@Test("A cancelled request never reaches the presenter")
	func cancelledRequestDoesNotPresent() async {
		let presenter = RecordingAlertPresenter()
		let request = AlertRequest(title: "Title", body: "Body", defaultButton: "Continue", alternateButton: "Cancel")
		let task = Task { await ask(request, on: .mainWindow, using: presenter) }
		task.cancel()
		#expect(await task.value.response == .alternate)
		#expect(presenter.requests.isEmpty)
	}

	@Test("A request without a suppression key is presented as written, where the caller asked")
	func plainRequestIsPresented() async {
		let presenter = RecordingAlertPresenter(response: .alternate)
		let request = AlertRequest(title: "Title", body: "Body", defaultButton: "OK", alternateButton: "Cancel")

		let outcome = await ask(request, on: .anyVisibleWindow, using: presenter)

		#expect(outcome == AlertOutcome(response: .alternate, isSuppressed: false))
		#expect(presenter.requests.map(\.title) == ["Title"])
		#expect(presenter.requests.first?.suppressionKey == nil)
		#expect(presenter.requests.first?.suppressionText == nil)
		#expect(presenter.presentations == [.anyVisibleWindow])
	}

	@Test("A suppression key is prefixed and given default checkbox text")
	func suppressionKeyIsResolved() async {
		let presenter = RecordingAlertPresenter()
		let baseKey = Self.uniqueKey()
		let request = AlertRequest(title: "Title", body: "Body", defaultButton: "OK", suppressionKey: baseKey)

		_ = await ask(request, using: presenter)

		let presented = presenter.requests.first
		#expect(presented?.suppressionKey == AlertSuppression.suppressionKey(withBase: baseKey))
		#expect(presented?.suppressionKey != baseKey)
		#expect(presented?.suppressionText == PromptStrings.Alert.doNotAskAgain)
	}

	@Test("An already-prefixed suppression key is not prefixed twice")
	func suppressionKeyIsNotDoublePrefixed() {
		let resolved = AlertSuppression.suppressionKey(withBase: Self.uniqueKey())
		#expect(AlertSuppression.suppressionKey(withBase: resolved) == resolved)
	}

	@Test("An answer that confirms is recorded and repeated", arguments: [AlertResponse.default, .other])
	func suppressedRunsRepeatTheRecordedButton(response: AlertResponse) async {
		let baseKey = Self.uniqueKey()
		let request = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Open", alternateButton: "Cancel",
			otherButton: "Later", suppressionKey: baseKey
		)

		let first = RecordingAlertPresenter(response: response, suppressionChecked: true)
		#expect(await ask(request, using: first) == AlertOutcome(response: response, isSuppressed: true))

		let second = RecordingAlertPresenter(response: .alternate)
		let outcome = await ask(request, using: second)

		#expect(second.requests.isEmpty)
		#expect(outcome == AlertOutcome(response: response, isSuppressed: true))
	}

	/// A remembered Cancel would leave a command that never does anything.
	@Test("Cancelling with the checkbox ticked records nothing, and the next run asks again")
	func cancelIsNotRecorded() async {
		let baseKey = Self.uniqueKey()
		let request = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Delete", alternateButton: "Cancel", suppressionKey: baseKey
		)

		let first = RecordingAlertPresenter(response: .alternate, suppressionChecked: true)
		#expect(await ask(request, using: first) == AlertOutcome(response: .alternate, isSuppressed: false))
		#expect(Self.recorded(baseKey) == nil)

		let second = RecordingAlertPresenter(response: .default)
		#expect(await ask(request, using: second).response == .default)
		#expect(second.requests.count == 1)
	}

	@Test("A stored Cancel is ignored, so the reader is asked")
	func storedCancelIsIgnored() async {
		let baseKey = Self.uniqueKey()
		AlertSuppression.record(.alternate, fullKey: AlertSuppression.suppressionKey(withBase: baseKey))
		let request = AlertRequest(
			title: "Title", body: "Body", defaultButton: "Delete", alternateButton: "Cancel", suppressionKey: baseKey
		)

		let presenter = RecordingAlertPresenter(response: .default)

		#expect(await ask(request, using: presenter) == AlertOutcome(response: .default, isSuppressed: false))
		#expect(presenter.requests.count == 1)
	}

	@Test("A notice can be turned off with its only button")
	func noticeIsRecorded() async {
		let baseKey = Self.uniqueKey()
		let request = AlertRequest(title: "Title", body: "Body", defaultButton: "OK", suppressionKey: baseKey)

		_ = await ask(request, using: RecordingAlertPresenter(response: .default, suppressionChecked: true))
		let second = RecordingAlertPresenter()
		_ = await ask(request, using: second)

		#expect(Self.recorded(baseKey) == .default)
		#expect(second.requests.isEmpty)
	}

	@Test("A suppression flag with no recorded answer reads as the default button")
	func suppressionFlagWithoutAnAnswerReadsAsTheDefaultButton() async {
		let baseKey = Self.uniqueKey()
		// What a hand-edited plist can hold: the flag, and nothing about the answer.
		SettingsKey(
			AlertSuppression.suppressionKey(withBase: baseKey),
			default: false,
			traits: [.unregistered, .uncatalogued]
		).value = true

		let presenter = RecordingAlertPresenter(response: .other)
		let outcome = await ask(
			AlertRequest(title: "Title", body: "Body", defaultButton: "OK", suppressionKey: baseKey),
			using: presenter
		)

		#expect(presenter.requests.isEmpty)
		#expect(outcome == AlertOutcome(response: .default, isSuppressed: true))
	}

	@Test("Leaving the checkbox alone records nothing")
	func unsuppressedAlertRecordsNothing() async {
		let baseKey = Self.uniqueKey()
		let request = AlertRequest(title: "Title", body: "Body", defaultButton: "OK", suppressionKey: baseKey)

		let outcome = await ask(request, using: RecordingAlertPresenter(suppressionChecked: false))

		#expect(outcome.isSuppressed == false)
		#expect(Self.recorded(baseKey) == nil)
	}

	@Test("Caller-supplied checkbox text is kept")
	func explicitSuppressionTextIsKept() async {
		let presenter = RecordingAlertPresenter()
		let request = AlertRequest(
			title: "Title", body: "Body", defaultButton: "OK",
			suppressionKey: Self.uniqueKey(), suppressionText: "Never mention this again"
		)

		_ = await ask(request, using: presenter)

		#expect(presenter.requests.first?.suppressionText == "Never mention this again")
	}
}
