// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The mIRC control codes a message body carries, as the UTF-16 code units the
/// scanners and serialisers compare against.
public nonisolated enum TextFormatterControlCharacter {
	public static let colorDigit: unichar = 0x03
	public static let colorHex: unichar = 0x04
	public static let bold: unichar = 0x02
	public static let italic: unichar = 0x1D
	/// Swaps the foreground and background colours. Some old clients drew it
	/// as italic; modern ones, and the specification, mean reverse colours.
	static let reverse: unichar = 0x16
	public static let monospace: unichar = 0x11
	public static let strikethrough: unichar = 0x1E
	public static let underline: unichar = 0x1F
	static let terminator: unichar = 0x0F
}

public nonisolated enum TextFormatterColor {
	public static let maximumPaletteIndex = 98
}
