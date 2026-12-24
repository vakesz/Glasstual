// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The mIRC control codes a message body carries, as the UTF-16 code units the
/// scanners and serialisers compare against.
nonisolated enum TextFormatterControlCharacter {
	static let colorDigit: unichar = 0x03
	static let colorHex: unichar = 0x04
	static let bold: unichar = 0x02
	static let italic: unichar = 0x1D
	/// Swaps the foreground and background colours. Some old clients drew it
	/// as italic; modern ones, and the specification, mean reverse colours.
	static let reverse: unichar = 0x16
	static let monospace: unichar = 0x11
	static let strikethrough: unichar = 0x1E
	static let underline: unichar = 0x1F
	static let terminator: unichar = 0x0F
}

nonisolated enum TextFormatterColor {
	static let maximumPaletteIndex = 98
}
