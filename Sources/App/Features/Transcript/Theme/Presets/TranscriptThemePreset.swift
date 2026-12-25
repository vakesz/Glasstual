// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The colour choices of the preset menu.

 Standard is the palette of Lines and Bubbles, which follows the system
 colours. Classic is the palette the default shipped before that, for a reader
 who preferred it.

 A preset is a value, not a format: applying one writes an ordinary versioned
 ``TranscriptTheme`` document, so import, export, validation and the
 increased-contrast pairs work exactly as they do for a hand-built theme. The
 increased-contrast columns below mirror the default palette's strategy —
 plain grounds with black text in light mode, black grounds with white text
 in dark mode — which is what holds the AAA floors the contrast tests check.
 */
nonisolated enum TranscriptThemePreset: String, CaseIterable, Identifiable, Sendable {
	case standard
	case classic
	case github
	case tokyoNight
	case oneDark
	case dracula
	case nord
	case solarized

	var id: String {
		rawValue
	}

	/** The name stored on a theme of this preset with `layout`.

	 Proper nouns by design — GitHub, Tokyo Night, Dracula and the rest travel
	 the way product names do — so they are stored verbatim and never
	 localized. Classic is the one common word, so it is stored verbatim like
	 the rest and shown through ``displayTitle``. Standard colours carry the
	 name of the shipped theme of their layout. */
	func storedName(for layout: TranscriptThemeLayout) -> String {
		switch self {
		case .standard:
			switch layout {
			case .lines: TranscriptTheme.lines.name
			case .bubbles: TranscriptTheme.bubbles.name
			}
		case .classic: "Classic"
		case .github: "GitHub"
		case .tokyoNight: "Tokyo Night"
		case .oneDark: "One Dark"
		case .dracula: "Dracula"
		case .nord: "Nord"
		case .solarized: "Solarized"
		}
	}

	/// The name shown in the preset menu.
	var displayTitle: String {
		switch self {
		case .standard: String(localized: .TranscriptTheme.defaultColors)
		case .classic: String(localized: .TranscriptTheme.classicPreset)
		default: storedName(for: .lines)
		}
	}

	/// The preset as a shipped theme of its own: its palette under its stored
	/// name, with the Lines layout and the default fonts, spacing and formats.
	func theme() -> TranscriptTheme {
		TranscriptTheme(name: storedName(for: .lines), layout: .lines, palette: palette)
	}

	/// `theme` in this preset's colours and under its name. The layout, fonts,
	/// spacing and formats stay the reader's own.
	func applying(to theme: TranscriptTheme) -> TranscriptTheme {
		var applied = theme
		applied.name = storedName(for: theme.layout)
		applied.palette = palette
		return applied
	}

	/// Every shipped theme value: Bubbles and each preset, of which the
	/// standard one is Lines. A stored theme matching none of these is a
	/// customization.
	static var allShippedThemes: [TranscriptTheme] {
		[.bubbles] + allCases.map { $0.theme() }
	}

	private var palette: TranscriptThemePalette {
		switch self {
		case .standard: TranscriptTheme.lines.palette
		case .classic: .classic
		case .github: .github
		case .tokyoNight: .tokyoNight
		case .oneDark: .oneDark
		case .dracula: .dracula
		case .nord: .nord
		case .solarized: .solarized
		}
	}
}
