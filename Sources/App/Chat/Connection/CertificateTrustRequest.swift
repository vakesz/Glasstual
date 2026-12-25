// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** A connection owns its pending trust decision, including the wait for the
 certificate export and for the panels of other connections. Cancellation refuses
 trust exactly once and dismisses only this prompt. */
@MainActor
final class CertificateTrustRequest {
	typealias Presenter = (SecureConnectionInformation, @escaping (Bool) -> Void) -> (() -> Void)?

	private enum State {
		/// For the certificate, for its turn, or for both.
		case waiting(Presenter)
		case presenting
		case visible(dismiss: () -> Void)
		case finished
	}

	private var state: State
	private var hasTurn: Bool
	private var decided: ((Bool) -> Void)?
	/// What the user is asked about, once the host exported it.
	private(set) var information: SecureConnectionInformation?

	/// A request that `waitsForTurn` shows nothing until ``takeTurn()``.
	init(waitsForTurn: Bool = false, present: @escaping Presenter, decided: @escaping (Bool) -> Void) {
		state = .waiting(present)
		hasTurn = !waitsForTurn
		self.decided = decided
	}

	isolated deinit { finish(false) }

	func present(_ information: SecureConnectionInformation) {
		guard case .waiting = state, self.information == nil else { return }
		self.information = information
		showIfReady()
	}

	/// Nothing else is being asked any more.
	func takeTurn() {
		hasTurn = true
		showIfReady()
	}

	private func showIfReady() {
		guard hasTurn, let information, case let .waiting(present) = state else { return }
		state = .presenting
		let dismiss = present(information) { [weak self] trusted in
			self?.finish(trusted)
		}
		// A presenter may complete or be cancelled before returning its dismiss action.
		guard case .presenting = state else {
			dismiss?()
			return
		}
		if let dismiss {
			state = .visible(dismiss: dismiss)
		} else {
			finish(false)
		}
	}

	func cancel() {
		finish(false)
	}

	private func finish(_ trusted: Bool) {
		if case .finished = state {
			return
		}
		let previous = state
		state = .finished
		let completion = decided
		decided = nil
		if case let .visible(dismiss) = previous {
			dismiss()
		}
		completion?(trusted)
	}
}
