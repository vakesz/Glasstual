// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** What the user's message rules make of an inbound message.

 The rules themselves are the user's, edited in Settings and stored there; the
 inbound path only asks, and carries out the answer. A session with no rule list
 shows everything it receives. */
@MainActor
protocol MessageRuleFiltering: AnyObject {
	/// What the first rule that matches `subject` asks for. Asking twice gives
	/// the same answer: only ``claimAction(ruleID:)`` counts against a rule's
	/// flood control.
	func evaluate(_ subject: MessageRuleSubject, onSession session: ServerSession) -> MessageRuleOutcome

	/// Whether the rule may act now. Answering `true` starts its flood-control
	/// interval, so this is asked once for each action, right before it runs.
	func claimAction(ruleID: String) -> Bool
}
