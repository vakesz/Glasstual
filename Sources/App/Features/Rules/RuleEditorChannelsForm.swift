// Copyright (c) 2015 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

struct MessageRuleChannelOption: Identifiable {
	let id: String
	let name: String
}

struct MessageRuleSessionOption: Identifiable {
	let id: String
	let name: String
	let channels: [MessageRuleChannelOption]

	/// The connections in `sessions` and their channels, as the editor lists
	/// them for a rule limited to specific conversations.
	static func options(for sessions: [ServerSession]) -> [MessageRuleSessionOption] {
		sessions.map { session in
			MessageRuleSessionOption(
				id: session.uniqueIdentifier,
				name: session.networkName ?? session.serverAddress ?? session.userNickname,
				channels: session.conversationList.filter(\.isChannel).map {
					MessageRuleChannelOption(id: $0.uniqueIdentifier, name: $0.name)
				}
			)
		}
	}
}

/// The Channels tab: which conversations the rule applies to.
struct RuleEditorChannelsForm: View {
	@Bindable var model: RuleEditorModel
	let sessions: [MessageRuleSessionOption]

	var body: some View {
		Form {
			Picker(String(localized: .Rules.limitRuleLabel), selection: $model.rule.destination) {
				ForEach(MessageRuleDestination.allCases) { destination in
					Text(destinationTitle(destination)).tag(destination)
				}
			}
			.pickerStyle(.radioGroup)

			if model.rule.destination == .specificItems {
				Section(String(localized: .Rules.specificItemsSection)) {
					if sessions.isEmpty {
						ContentUnavailableView(
							String(localized: .Rules.noConnectedServersTitle),
							systemImage: "network.slash"
						)
						.frame(minHeight: 180)
					} else {
						List(sessions) { session in
							sessionSelection(session)
							ForEach(session.channels) { channel in
								Toggle(channel.name, isOn: channelSelection(channel, in: session))
									.toggleStyle(.checkbox)
									.disabled(model.rule.limitedSessionIDs.contains(session.id))
									.padding(.leading, 22)
							}
						}
						.listStyle(.inset(alternatesRowBackgrounds: true))
						.frame(minHeight: 220)
					}
				}
			}
		}
		.formStyle(.grouped)
	}

	private func sessionSelection(_ session: MessageRuleSessionOption) -> some View {
		Button {
			if let index = model.rule.limitedSessionIDs.firstIndex(of: session.id) {
				model.rule.limitedSessionIDs.remove(at: index)
			} else {
				model.rule.limitedSessionIDs.append(session.id)
				let channelIDs = Set(session.channels.map(\.id))
				model.rule.limitedChannelIDs.removeAll { channelIDs.contains($0) }
			}
		} label: {
			HStack(spacing: 6) {
				Image(systemName: sessionSelectionSymbol(session))
					.accessibilityHidden(true)
				Text(session.name)
					.fontWeight(.semibold)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.buttonStyle(.plain)
		.accessibilityValue(sessionSelectionDescription(session))
	}

	private func sessionSelectionDescription(_ session: MessageRuleSessionOption) -> LocalizedStringResource {
		if model.rule.limitedSessionIDs.contains(session.id) {
			return .Rules.allChannelsSelected
		}
		if session.channels.contains(where: { model.rule.limitedChannelIDs.contains($0.id) }) {
			return .Rules.someChannelsSelected
		}
		return .Rules.noChannelsSelected
	}

	private func sessionSelectionSymbol(_ session: MessageRuleSessionOption) -> String {
		if model.rule.limitedSessionIDs.contains(session.id) {
			return "checkmark.square"
		}
		if session.channels.contains(where: { model.rule.limitedChannelIDs.contains($0.id) }) {
			return "minus.square"
		}
		return "square"
	}

	private func channelSelection(
		_ channel: MessageRuleChannelOption,
		in session: MessageRuleSessionOption
	) -> Binding<Bool> {
		Binding(
			get: {
				model.rule.limitedSessionIDs.contains(session.id) || model.rule.limitedChannelIDs.contains(channel.id)
			},
			set: { selected in
				guard model.rule.limitedSessionIDs.contains(session.id) == false else { return }
				if selected {
					if model.rule.limitedChannelIDs.contains(channel.id) == false {
						model.rule.limitedChannelIDs.append(channel.id)
					}
				} else {
					model.rule.limitedChannelIDs.removeAll { $0 == channel.id }
				}
			}
		)
	}

	private func destinationTitle(_ destination: MessageRuleDestination) -> String {
		let resource: LocalizedStringResource = switch destination {
		case .unrestricted: .Rules.unrestrictedDestination
		case .channels: .Rules.channelsDestination
		case .privateMessages: .Rules.privateMessagesDestination
		case .specificItems: .Rules.specificItemsDestination
		}
		return String(localized: resource)
	}
}
