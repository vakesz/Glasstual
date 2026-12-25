// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension SettingsPane {
	/// The heading the pane wears when a row gathers it with its neighbours.
	var title: LocalizedStringResource {
		switch self {
		case .advanced: .Settings.headingOtherSettings
		case .channelManagement: .Settings.channelManagement
		case .commandScope: .Settings.commandScope
		case .controls: .Settings.titleOfTheControls
		case .defaultIRCopMessages: .Settings.ircopMessages
		case .defaultIdentity: .Settings.defaultIdentity
		case .fileTransfers: .Settings.fileTransfers
		case .floodControl: .Settings.floodControl
		case .general: .Settings.titleOfTheGeneral
		case .highlights: .Settings.titleOfTheHighlights
		case .incomingData: .Settings.incomingData
		case .interface: .Settings.titleOfTheInterface
		case .ircv3: .Settings.titleOfTheIrcv3
		case .logLocation: .Settings.logLocation
		case .notifications: .Settings.titleOfTheNotifications
		case .rules: .Settings.rules
		case .style: .Settings.titleOfTheStyle
		}
	}
}
