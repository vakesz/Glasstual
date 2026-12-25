// Copyright (c) 2015 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

private enum RuleEditorTab: Hashable {
	case rule
	case channels
	case events
	case sender
	case notes
	case advanced
}

private struct RuleActionPlaceholder: Identifiable {
	let id: String
	let title: LocalizedStringResource

	static let all: [Self] = [
		Self(id: "%_channelName_%", title: .Rules.tokenChannelName),
		Self(id: "%_localNickname_%", title: .Rules.tokenLocalNickname),
		Self(id: "%_networkName_%", title: .Rules.tokenNetworkName),
		Self(id: "%_originalMessage_%", title: .Rules.tokenOriginalMessage),
		Self(id: "%_senderNickname_%", title: .Rules.tokenSenderNickname),
		Self(id: "%_senderUsername_%", title: .Rules.tokenSenderUsername),
		Self(id: "%_senderAddress_%", title: .Rules.tokenSenderAddress),
		Self(id: "%_senderHostmask_%", title: .Rules.tokenSenderHostmask),
		Self(id: "%_serverAddress_%", title: .Rules.tokenServerAddress),
		Self(id: "%_Parameter_0_%", title: .Rules.tokenParameter1),
		Self(id: "%_Parameter_1_%", title: .Rules.tokenParameter2),
		Self(id: "%_Parameter_2_%", title: .Rules.tokenParameter3),
		Self(id: "%_Parameter_3_%", title: .Rules.tokenParameter4),
		Self(id: "%_Parameter_4_%", title: .Rules.tokenParameter5),
		Self(id: "%_Parameter_5_%", title: .Rules.tokenParameter6),
		Self(id: "%_Parameter_6_%", title: .Rules.tokenParameter7),
		Self(id: "%_Parameter_7_%", title: .Rules.tokenParameter8),
		Self(id: "%_Parameter_8_%", title: .Rules.tokenParameter9),
	]
}

struct RuleEditorView: View {
	/// What the two match fields promise: how much of a message a pattern sees,
	/// and that a pattern which can backtrack without bound is refused here
	/// rather than discovered when a peer sends the line that triggers it.
	static let patternLimitsExplanation = String(
		localized: .Rules.regularExpressionLimitsExplanation(
			MessageRuleMatcher.subjectByteLimit.formatted(.number)
		)
	)

	@State private var model: RuleEditorModel
	@State private var selectedTab: RuleEditorTab = .rule

	let sessions: [MessageRuleSessionOption]
	let onSave: (MessageRule) -> Void
	let onCancel: () -> Void

	init(
		rule: MessageRule,
		sessions: [MessageRuleSessionOption],
		onSave: @escaping (MessageRule) -> Void,
		onCancel: @escaping () -> Void
	) {
		_model = State(initialValue: RuleEditorModel(rule: rule))
		self.sessions = sessions
		self.onSave = onSave
		self.onCancel = onCancel
	}

	var body: some View {
		VStack(spacing: 0) {
			TabView(selection: $selectedTab) {
				generalForm
					.tabItem { Text(String(localized: .Rules.ruleTab)) }
					.tag(RuleEditorTab.rule)
				RuleEditorChannelsForm(model: model, sessions: sessions)
					.tabItem { Text(String(localized: .Rules.channelsTab)) }
					.tag(RuleEditorTab.channels)
				RuleEditorEventsForm(model: model)
					.tabItem { Text(String(localized: .Rules.eventsTab)) }
					.tag(RuleEditorTab.events)
				RuleEditorSenderForm(model: model)
					.tabItem { Text(String(localized: .Rules.senderTab)) }
					.tag(RuleEditorTab.sender)
				notesForm
					.tabItem { Text(String(localized: .Rules.notesTab)) }
					.tag(RuleEditorTab.notes)
				advancedForm
					.tabItem { Text(String(localized: .Rules.advancedTab)) }
					.tag(RuleEditorTab.advanced)
			}
			.padding(SheetMetrics.margin)

			SheetActions(
				confirmTitle: Text(PromptStrings.Action.save),
				confirmIsDisabled: model.canSave == false,
				confirm: save,
				cancel: onCancel
			)
		}
		.frame(minWidth: 680, idealWidth: 680, minHeight: 560, idealHeight: 560)
	}

	private func save() {
		guard let submitted = model.ruleForSubmission() else { return }
		onSave(submitted)
	}

	private var generalForm: some View {
		Form {
			TextField(String(localized: .Rules.ruleTitleLabel), text: $model.rule.title)
			TextField(String(localized: .Rules.ruleMatchLabel), text: $model.rule.match)
			validationMessage(model.matchError)
			Text(Self.patternLimitsExplanation)
				.font(.caption)
				.foregroundStyle(.secondary)

			Section(String(localized: .Rules.ruleActionSection)) {
				TextEditor(text: $model.rule.action)
					.font(.body.monospaced())
					.frame(minHeight: 110)
					.accessibilityLabel(.Rules.ruleActionSection)
				validationMessage(model.actionError)
				Menu(String(localized: .Rules.insertPlaceholderButton)) {
					ForEach(RuleActionPlaceholder.all) { placeholder in
						Button(String(localized: placeholder.title)) {
							model.rule.action.append(placeholder.id)
						}
					}
				}
			}
		}
		.formStyle(.grouped)
	}

	private var notesForm: some View {
		Form {
			Section(String(localized: .Rules.notesSection)) {
				TextEditor(text: $model.rule.notes)
					.frame(minHeight: 300)
					.accessibilityLabel(.Rules.notesSection)
			}
		}
		.formStyle(.grouped)
	}

	private var advancedForm: some View {
		Form {
			Section {
				Toggle(
					String(localized: .Rules.hideOriginalMessageToggle),
					isOn: $model.rule.ignoresContent
				)
				.toggleStyle(.checkbox)
				Toggle(String(localized: .Rules.logRuleMatchToggle), isOn: $model.rule.logsMatch)
					.toggleStyle(.checkbox)
			}

			Section(String(localized: .Rules.forwardDestinationSection)) {
				TextField(
					String(localized: .Rules.forwardDestinationLabel),
					text: $model.rule.forwardDestination
				)
				validationMessage(model.forwardDestinationError)
			}

			Section(String(localized: .Rules.floodControlSection)) {
				TextField(
					String(localized: .Rules.floodControlSecondsLabel),
					value: $model.rule.actionFloodControlInterval,
					format: .number
				)
				Text(String(localized: .Rules.zeroDisablesExplanation))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
	}

	@ViewBuilder
	private func validationMessage(_ message: String?) -> some View {
		if let message {
			ValidationMessageLabel(message)
		}
	}
}
