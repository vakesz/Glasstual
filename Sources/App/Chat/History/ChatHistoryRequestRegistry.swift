// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The history requests in flight, and which batch answers which of them.

 A conversation has one slot, whatever the request in it is for: without labels
 a reply names nothing but its target, so two requests about one conversation
 could not be told apart. `TARGETS` is about no conversation and has a slot of
 its own. */
struct ChatHistoryRequestRegistry {
	/// Keyed by conversation identity, independent of CASEMAPPING.
	private var requests: [String: PendingChatHistoryRequest] = [:]
	private(set) var targets: PendingChatHistoryRequest?
	/** The request each open batch answers, by batch token.

	 Decided when the batch opens. The request may be gone by the time it
	 closes, and the entry is what says its lines belong to nobody then. */
	private var requestsByBatchToken: [String: PendingChatHistoryRequest] = [:]

	var isEmpty: Bool {
		requests.isEmpty && targets == nil
	}

	var scrollBackCount: Int {
		requests.values.count { $0.scrollBackRequest != nil }
	}

	/// The request in the slot of the conversation with this identity.
	func request(for conversationIdentifier: String) -> PendingChatHistoryRequest? {
		requests[conversationIdentifier]
	}

	func scrollBack(withIdentifier identifier: UUID) -> PendingChatHistoryRequest? {
		requests.values.first { $0.scrollBackRequest?.id == identifier }
	}

	func contains(_ request: PendingChatHistoryRequest) -> Bool {
		targets === request || requests.values.contains { $0 === request }
	}

	/// Takes the slot `request` is for. Answers `false`, and changes nothing,
	/// when another request has it.
	mutating func register(_ request: PendingChatHistoryRequest) -> Bool {
		if case .targets = request.kind {
			guard targets == nil else { return false }
			targets = request
			return true
		}
		guard let key = request.conversation?.uniqueIdentifier, requests[key] == nil else { return false }
		requests[key] = request
		return true
	}

	/// Frees the slot of `request`, and reports whether it still had one.
	@discardableResult
	mutating func remove(_ request: PendingChatHistoryRequest) -> Bool {
		if targets === request {
			targets = nil
			return true
		}
		guard let key = requests.first(where: { $0.value === request })?.key else { return false }
		requests.removeValue(forKey: key)
		return true
	}

	/// Empties every slot and returns what was in them.
	mutating func removeAll() -> [PendingChatHistoryRequest] {
		let all = Array(requests.values) + [targets].compactMap(\.self)
		self = Self()
		return all
	}

	/// Stops the clock on every answer. The requests keep their slots.
	func stopTimeouts() {
		for request in Array(requests.values) + [targets].compactMap(\.self) {
			request.stopTimeout()
		}
	}

	// MARK: - Answers

	/// The request a batch answers: the one with its label, or without a label
	/// the unlabelled one about the same conversation.
	func answered(byLabel label: String?, conversation: String?, connection: String?) -> PendingChatHistoryRequest? {
		let match = label.map { request(withLabel: $0) } ?? conversation.flatMap { requests[$0] }
		guard let match, match.label == label, match.connectionIdentifier == connection else { return nil }
		return match
	}

	/// The `TARGETS` request a batch with `label` answers.
	func answeredTargets(byLabel label: String?, connection: String?) -> PendingChatHistoryRequest? {
		guard let targets, targets.connectionIdentifier == connection,
		      targets.label == nil || targets.label == label else { return nil }
		return targets
	}

	/// The request a FAIL ends. Without a label it must be about the
	/// conversation and the subcommand the failure names.
	func failed(label: String?, conversation: String?, subcommand: String) -> PendingChatHistoryRequest? {
		if subcommand == "TARGETS" {
			return targets
		}
		if let label {
			return request(withLabel: label)
		}
		guard let match = conversation.flatMap({ requests[$0] }), match.label == nil, match.subcommand == subcommand
		else { return nil }
		return match
	}

	private func request(withLabel label: String) -> PendingChatHistoryRequest? {
		targets?.label == label ? targets : requests.values.first { $0.label == label }
	}

	// MARK: - Batches

	/// Records that the batch opened with `token` answers `request`. A batch
	/// that is never closed would leave its entry behind, so the entries of
	/// batches that are not open any more are dropped here.
	mutating func associate(_ request: PendingChatHistoryRequest, withBatch token: String, isOpen: (String) -> Bool) {
		requestsByBatchToken = requestsByBatchToken.filter { isOpen($0.key) }
		requestsByBatchToken[token] = request
	}

	/// The request the closing batch was recorded as answering.
	mutating func takeRequest(answeredByBatch token: String) -> PendingChatHistoryRequest? {
		requestsByBatchToken.removeValue(forKey: token)
	}
}
