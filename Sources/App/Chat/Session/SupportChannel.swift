// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// The application's own channels, which the Help menu and the
/// `glasstual://support-channel` link both open.
enum SupportChannel: String, Sendable {
	case help = "#glasstual"
	case testing = "#glasstual-testing"

	static let serverInfo = "irc.libera.chat +6697"
}
