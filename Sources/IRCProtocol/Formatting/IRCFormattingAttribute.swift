// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The marks the formatting parser leaves on the string it returns: received
 text on its way to the transcript. ``TextFormatterAttributeName`` marks text
 a person is composing.

 They live on a transient `NSMutableAttributedString`: nothing persists them
 and the names carry no compatibility requirement. */
public nonisolated enum IRCFormattingAttribute {
	public static let foregroundColor = NSAttributedString.Key("GlasstualRendererForegroundColor")
	public static let backgroundColor = NSAttributedString.Key("GlasstualRendererBackgroundColor")
	public static let bold = NSAttributedString.Key("GlasstualRendererBold")
	public static let italic = NSAttributedString.Key("GlasstualRendererItalic")
	public static let monospace = NSAttributedString.Key("GlasstualRendererMonospace")
	public static let strikethrough = NSAttributedString.Key("GlasstualRendererStrikethrough")
	public static let underline = NSAttributedString.Key("GlasstualRendererUnderline")
	public static let reverse = NSAttributedString.Key("GlasstualRendererReverse")
}
