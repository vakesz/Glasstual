// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The one place a question is asked, whichever form it takes.

 Every question is recorded in the registry under a number, so a typed command
 can answer it in either form. Then it is shown: as an alert through the
 system alert presenter, or as a card in a conversation, which the
 conversation draws from the registry. A question the reader asked not to see
 again is answered from the recorded choice without being shown at all, in
 either form. */
@MainActor
final class PromptRouter: PromptPresenting {
	let registry: PendingPromptRegistry
	private let dialogs: any AlertPresenter

	/// The reader's choice, read when each question is asked.
	var style: @MainActor () -> InteractionStyle = { SettingsKeys.Interaction.style.value }
	/// The chat item a question about `scope` appears in, or `nil` when there
	/// is no conversation to show it in.
	var resolveAnchor: @MainActor (PromptScope) -> String? = { _ in nil }
	/// Brings the main window forward for a question the reader just raised.
	var revealWindow: @MainActor () -> Void = {}
	/// Tells assistive technology a question appeared in the conversation.
	var announce: @MainActor (PendingPrompt) -> Void = { _ in }

	init(registry: PendingPromptRegistry, dialogs: any AlertPresenter = SystemAlertPresenter()) {
		self.registry = registry
		self.dialogs = dialogs
	}

	/// Asks `request` in the form the reader chose and `scope` allows. One kept
	/// to the conversation with none to show it in gets its Escape answer.
	func ask(_ request: AlertRequest, about scope: PromptScope) async -> PromptAnswer {
		await ask(request, scope: scope) { prepared in
			guard let route = PromptRouting.route(
				style: style(),
				allowsInline: prepared.allowsInline,
				isConversationOnly: prepared.isConversationOnly,
				origin: scope.origin,
				anchor: resolveAnchor(scope),
				revealsMainWindow: scope.revealsMainWindow
			) else { return nil }
			let presentation: AlertPresentation = scope.revealsMainWindow ? .mainWindow : .anyVisibleWindow
			return (route, route.itemID == nil ? presentation : nil)
		}
	}

	/// Asks `request` as an alert where `presentation` says. It belongs to no
	/// session, so closing one never answers it.
	func ask(_ request: AlertRequest, on presentation: AlertPresentation) async -> PromptAnswer {
		await ask(request, scope: .guiSurface) { _ in (presentation.route, presentation) }
	}

	/// Asks from a synchronous action and delivers the answer on the main actor.
	func present(
		_ request: AlertRequest,
		about scope: PromptScope,
		completion: (@MainActor (PromptAnswer) -> Void)? = nil
	) {
		Task {
			let answer = await ask(request, about: scope)
			completion?(answer)
		}
	}

	/// Shows an alert from a synchronous action and delivers its answer on the
	/// main actor.
	func present(
		_ request: AlertRequest,
		on presentation: AlertPresentation = .mainWindow,
		completion: AlertCompletion? = nil
	) {
		Task {
			let outcome = await ask(request, on: presentation).outcome
			completion?(outcome)
		}
	}

	/// `place` names the route a question takes, and the alert's place when it
	/// is one. `nil` leaves the question unasked.
	private func ask(
		_ request: AlertRequest,
		scope: PromptScope,
		place: (AlertRequest) -> (route: PromptRoute, presentation: AlertPresentation?)?
	) async -> PromptAnswer {
		guard Task.isCancelled == false else { return .escape(for: request) }
		let prepared: AlertRequest
		let suppressionKey: String?
		switch Alerts.prepare(request) {
		case let .suppressed(response):
			return PromptAnswer(outcome: AlertOutcome(response: response, isSuppressed: true))
		case let .show(request, key):
			prepared = request
			suppressionKey = key
		}

		guard let (route, presentation) = place(prepared) else { return .escape(for: prepared) }
		let (prompt, isNew) = registry.register(prepared, scope: scope, route: route)
		if isNew {
			show(prompt, in: presentation)
		}

		let waiter = UUID()
		let registry = registry
		let answer = await withTaskCancellationHandler {
			await registry.wait(for: prompt, waiter: waiter)
		} onCancel: {
			Task { @MainActor in registry.removeWaiter(waiter, from: prompt) }
		}
		return Alerts.finish(answer, to: prepared, suppressionKey: suppressionKey)
	}

	func withdrawPrompts(inSession sessionID: String, connectionBoundOnly: Bool) {
		registry.withdraw { prompt in
			prompt.scope.sessionID == sessionID && (connectionBoundOnly == false || prompt.scope.connection != nil)
		}
	}

	func withdrawPrompts(inConversation conversationID: String) {
		registry.withdraw { $0.scope.conversationID == conversationID }
	}

	/// Shows `prompt` as an alert on `presentation`, or in its conversation
	/// when there is none.
	private func show(_ prompt: PendingPrompt, in presentation: AlertPresentation?) {
		guard let presentation else {
			if prompt.scope.revealsMainWindow {
				revealWindow()
			}
			announce(prompt)
			return
		}
		let dialogs = dialogs
		let registry = registry
		prompt.dialog = Task { [weak prompt] in
			guard let prompt else { return }
			let result = await dialogs.present(prompt.request, in: presentation)
			registry.answer(prompt, with: result.response, text: result.text, remember: result.suppressionChecked)
		}
	}
}
