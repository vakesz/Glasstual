// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// What the first rule to match a message asks for. The session carries it out.
nonisolated struct MessageRuleOutcome: Sendable, Equatable {
	nonisolated struct Forward: Sendable, Equatable {
		/// The conversation the message is copied to.
		let destination: String
		let text: String
		/// Who the copy is shown as coming from. A command has no author line.
		let author: String?
		let kind: ChatLineKind
		let command: String
	}

	nonisolated struct Log: Sendable, Equatable {
		/// The console conversation the match is noted in.
		let console: String
		let text: String
	}

	/// The rule that matched, or `nil` when none did.
	var ruleID: String?
	var hidesMessage = false
	/// The commands the rule's action runs, with every token expanded.
	var commands: [String] = []
	var forward: Forward?
	var log: Log?

	/// No rule matched: the message is shown and nothing else happens.
	static let none = MessageRuleOutcome()
}
