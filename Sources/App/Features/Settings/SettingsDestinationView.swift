// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** What one sidebar row shows, drawn as one form whose sections carry the
 names of the settings they gather. */
struct SettingsDestinationView: View {
	let model: SettingsModel
	let destination: SettingsDestination

	/** One grouped, independently scrolling `Form`, with each setting a row of
	 its own: a `VStack` inside a grouped form counts as one row, so the
	 system's separators, spacing and label alignment would apply to the stack
	 rather than to the settings inside it. */
	var body: some View {
		Form {
			/* Every pane the window can show, gathered exactly as the sidebar row
			 that draws it gathers them: a row is named by its first pane, and the
			 panes it shows alongside it name the same view. */
			switch destination.id {
			case .general: GeneralPane(model: model)
			case .controls: ControlsPane(model: model)
			case .interface: InterfacePane(model: model)
			case .style: StylePane(model: model)
			case .notifications: NotificationsPane(model: model)
			case .highlights: HighlightsPane(model: model)
			case .rules: RulesPane(controller: model.dependencies.messageRules, sessions: { model.sessions })
			case .defaultIdentity, .defaultIRCopMessages: IdentityPane(model: model)
			case .commandScope, .channelManagement: CommandsPane(model: model)
			case .floodControl, .incomingData: ConnectionPane(model: model)
			case .ircv3: IRCv3Pane(model: model)
			case .fileTransfers: FileTransfersPane(model: model)
			case .logLocation, .advanced: AdvancedPane(model: model)
			}
		}
		.formStyle(.grouped)
	}
}
