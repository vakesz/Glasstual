// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** A block of related settings, drawn as one or more `Section`s inside the form
 of whichever sidebar row gathers it. */
nonisolated enum SettingsPane: String, CaseIterable, Sendable {
	case advanced
	case channelManagement
	case commandScope
	case controls
	case defaultIRCopMessages
	case defaultIdentity
	case fileTransfers
	case floodControl
	case general
	case highlights
	case incomingData
	case interface
	case ircv3
	case logLocation
	case notifications
	case rules
	case style
}
