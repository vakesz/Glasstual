// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol

nonisolated extension MircColorChannels {
	/// The channels as the colour they are drawn with.
	var color: NSColor {
		NSColor(
			deviceRed: CGFloat(red),
			green: CGFloat(green),
			blue: CGFloat(blue),
			alpha: CGFloat(alpha)
		)
	}
}
