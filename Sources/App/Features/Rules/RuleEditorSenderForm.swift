// Copyright (c) 2015 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Sender tab: whose messages the rule answers to.
struct RuleEditorSenderForm: View {
	@Bindable var model: RuleEditorModel

	var body: some View {
		Form {
			Section {
				Toggle(
					String(localized: .Rules.ignoreOperatorsToggle),
					isOn: $model.rule.ignoresOperators
				)
				.disabled(model.hasMessageEvent == false)
				Toggle(
					String(localized: .Rules.onlyMyMessagesToggle),
					isOn: $model.rule.isLimitedToMyself
				)
			}

			TextField(String(localized: .Rules.senderMatchLabel), text: $model.rule.senderMatch)
				.disabled(model.rule.isLimitedToMyself)
			if let message = model.senderMatchError {
				ValidationMessageLabel(message)
			}
			Text(RuleEditorView.patternLimitsExplanation)
				.font(.caption)
				.foregroundStyle(.secondary)

			Section(String(localized: .Rules.membershipAgeSection)) {
				Picker(
					String(localized: .Rules.ageComparatorLabel),
					selection: $model.rule.ageComparator
				) {
					Text(String(localized: .Rules.lessThanOption))
						.tag(MessageRuleAgeComparator.lessThan)
					Text(String(localized: .Rules.greaterThanOption))
						.tag(MessageRuleAgeComparator.greaterThan)
				}
				TextField(
					String(localized: .Rules.ageSecondsLabel),
					value: $model.rule.ageLimit,
					format: .number
				)
				Text(String(localized: .Rules.zeroDisablesExplanation))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
	}
}
