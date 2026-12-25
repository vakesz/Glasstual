// Copyright (c) 2015 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

private struct RuleEventOption: Identifiable {
	let event: MessageRuleEvent
	let title: LocalizedStringResource

	var id: UInt {
		event.rawValue
	}

	static let all: [Self] = [
		Self(event: .plainTextMessage, title: .Rules.plainTextMessageEvent),
		Self(event: .actionMessage, title: .Rules.actionMessageEvent),
		Self(event: .noticeMessage, title: .Rules.noticeMessageEvent),
		Self(event: .userJoinedChannel, title: .Rules.userJoinedChannelEvent),
		Self(event: .userLeftChannel, title: .Rules.userLeftChannelEvent),
		Self(event: .userKickedFromChannel, title: .Rules.userKickedFromChannelEvent),
		Self(event: .userDisconnected, title: .Rules.userDisconnectedEvent),
		Self(event: .userChangedNickname, title: .Rules.userChangedNicknameEvent),
		Self(event: .channelTopicReceived, title: .Rules.channelTopicReceivedEvent),
		Self(event: .channelTopicChanged, title: .Rules.channelTopicChangedEvent),
		Self(event: .channelModeReceived, title: .Rules.channelModeReceivedEvent),
		Self(event: .channelModeChanged, title: .Rules.channelModeChangedEvent),
	]
}

/// The Events tab: what the rule answers to.
struct RuleEditorEventsForm: View {
	@Bindable var model: RuleEditorModel

	var body: some View {
		Form {
			Section(String(localized: .Rules.standardEventsSection)) {
				LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
					ForEach(RuleEventOption.all) { option in
						Toggle(String(localized: option.title), isOn: eventBinding(option.event))
							.toggleStyle(.checkbox)
							.disabled(model.eventIsAvailable(option.event) == false)
					}
				}
			}

			Section(String(localized: .Rules.additionalCommandsSection)) {
				TextField(
					String(localized: .Rules.additionalCommandsPlaceholder),
					text: $model.commandsText
				)
				if let message = model.commandsError {
					ValidationMessageLabel(message)
				}
				Text(String(localized: .Rules.additionalCommandsExplanation))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
	}

	private func eventBinding(_ event: MessageRuleEvent) -> Binding<Bool> {
		Binding(
			get: { model.rule.events.contains(event) },
			set: { isEnabled in
				if isEnabled {
					model.rule.events.insert(event)
				} else {
					model.rule.events.remove(event)
				}
			}
		)
	}
}
