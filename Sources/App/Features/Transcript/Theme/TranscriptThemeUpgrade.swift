// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What an older theme document becomes in this build's format.

 A document only says what it stores, not which of its values the reader
 chose, so a default moves a stored theme only where the document shows the
 reader never chose: a palette that is still exactly the one an older build
 shipped, and formats on a theme that is still exactly a shipped theme. Any
 edit, however small, keeps everything the reader had. */
nonisolated enum TranscriptThemeUpgrade {
	/// The timestamp format versions 3 to 5 shipped.
	static let formerTimestampFormat = "%H:%M:%S"

	/// The nickname format versions 3 to 5 shipped, with the mode symbol.
	static let formerNicknameFormat = "%@%n:"

	/// The system palette version 5 shipped: the find highlight for mentions.
	static let formerDefaultPalette: TranscriptThemePalette = {
		var palette = TranscriptTheme.defaultPalette
		palette.highlightBackground = AdaptiveTranscriptColor(
			system: .findHighlight,
			fallback: TranscriptThemePalette.classic.highlightBackground
		)
		palette.highlightText = AdaptiveTranscriptColor(
			system: .textOnFindHighlight,
			fallback: TranscriptThemePalette.classic.highlightText
		)
		return palette
	}()

	/// `theme`, read from a document of an upgradable version, in this build's
	/// format.
	static func upgraded(_ theme: TranscriptTheme) -> TranscriptTheme {
		var upgraded = theme
		upgraded.formatVersion = TranscriptTheme.currentFormatVersion

		/* Before version 5 the default stored the Classic colours outright;
		 from then it stored the system palette. Either, untouched, is a reader
		 who never chose a colour. A version-5 Classic palette is the preset. */
		let usesFormerDefaultPalette = theme.palette == formerDefaultPalette
			|| (theme.formatVersion < 5 && theme.palette == .classic)
		if usesFormerDefaultPalette {
			upgraded.palette = TranscriptTheme.defaultPalette
		}

		var current = upgraded
		current.timestampFormat = TranscriptTheme.lines.timestampFormat
		current.nicknameFormat = TranscriptTheme.lines.nicknameFormat
		let hadFormerFormats = theme.timestampFormat == formerTimestampFormat
			&& theme.nicknameFormat == formerNicknameFormat
		if hadFormerFormats, TranscriptThemePreset.allShippedThemes.contains(current) {
			return current
		}
		return upgraded
	}
}
