// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
@testable import Glasstual
import Testing

/// The message rules a file can use to act, hide or forward, which the preview
/// has to name.
@MainActor
@Suite("Settings transfer rule risks")
struct SettingsTransferRuleRiskTests {
	private func rule(_ configure: (inout MessageRule) -> Void = { _ in }) -> MessageRule {
		var rule = MessageRule()
		rule.id = "rule"
		rule.title = "Rule"
		configure(&rule)
		return rule
	}

	private func ruleRisks(importing imported: MessageRule, over existing: MessageRule?) throws -> [SettingsRiskyChange] {
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		let key = SettingsKeys.Rules.messageRules
		if let existing {
			fixture.stores.set([.dictionary(existing.dictionaryValue)], for: key)
		}
		return try SettingsTransferPlan(
			archive: SettingsArchive(values: [key.name: [.dictionary(imported.dictionaryValue)]], unset: [], sessions: []),
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: []),
			mode: .merge
		).riskyChanges
	}

	@Test("A rule that starts hiding messages, or hides different ones, is shown")
	func hidingRuleIsShown() throws {
		let hiding = rule { $0.ignoresContent = true; $0.match = "spam" }
		let shown: [SettingsRiskyChange] = [.messageRuleHides(title: "Rule")]

		#expect(try ruleRisks(importing: hiding, over: nil) == shown)
		#expect(try ruleRisks(importing: hiding, over: rule { $0.match = "spam" }) == shown)
		#expect(try ruleRisks(importing: hiding, over: rule { $0.ignoresContent = true; $0.match = "scam" }) == shown)
		#expect(try ruleRisks(importing: hiding, over: hiding).isEmpty)
	}

	@Test("A rule that forwards somewhere new is shown with the destination")
	func forwardingRuleIsShown() throws {
		let forwarding = rule { $0.forwardDestination = "elsewhere" }

		#expect(try ruleRisks(importing: forwarding, over: nil) == [
			.messageRuleForwards(title: "Rule", destination: "elsewhere"),
		])
		#expect(try ruleRisks(importing: forwarding, over: rule { $0.forwardDestination = "here" }).count == 1)
		#expect(try ruleRisks(importing: forwarding, over: forwarding).isEmpty)
		#expect(try ruleRisks(importing: rule(), over: forwarding).isEmpty)
	}

	@Test("A rule that keeps its effects but answers other messages is shown", arguments: [
		{ $0.senderMatch = "trusted!*@*" },
		{ $0.isLimitedToMyself = true },
		{ $0.ignoresOperators = false },
		{ $0.ageLimit = 60 },
		{ $0.additionalCommands = ["WALLOPS"] },
		{ $0.destination = .specificItems },
		{ $0.limitedChannelIDs = ["channel"] },
		{ $0.limitedSessionIDs = ["session"] },
	] as [@Sendable (inout MessageRule) -> Void])
	func widenedRuleIsShown(_ limit: @Sendable (inout MessageRule) -> Void) throws {
		let imported = rule { $0.ignoresContent = true; $0.action = "/op %n"; $0.forwardDestination = "elsewhere" }
		var limited = imported
		limit(&limited)

		#expect(try ruleRisks(importing: imported, over: limited) == [
			.messageRuleAction(title: "Rule", action: "/op %n"),
			.messageRuleHides(title: "Rule"),
			.messageRuleForwards(title: "Rule", destination: "elsewhere"),
		])
	}
}
