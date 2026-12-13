// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The palette Glasstual shipped as its default before the default followed
 the system colours, kept as the Classic preset.

 Every role carries a second pair for the system's Increase Contrast
 setting. Those are not a darker shade for its own sake: each was picked to
 clear 7:1 against the ground it is drawn on — the WCAG AAA minimum, one
 step above the 4.5:1 the ordinary pair holds — and the dark ground itself
 drops to black so the whole transcript gains from it.
 `ThemePaletteContrastTests` holds both floors. */
nonisolated extension TranscriptThemePalette {
	static let classic = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xFFFFFF, dark: 0x1E1E1E, contrastLight: 0xFFFFFF, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x202124, dark: 0xF2F2F2, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x5F5F64, dark: 0xC2C2C6, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		/* A role of its own, added with the native transcript: timestamps used
			to be drawn in `secondaryText`. These are deliberately a step quieter
			than that — a timestamp is the least of what a line says — but the
			text also sits on the bubble grounds, and the quietest ground is the
			dark outgoing bubble, so the floor is the 4.5:1 the WCAG AA contrast
			minimum asks of body text, which this is a point smaller than, measured
			there: 4.59:1. The increased-contrast pair gives up that quietness,
			which is the whole point of the setting. */
		timestampText: TranscriptTheme.pair(light: 0x68686D, dark: 0xB6B6B9, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x65656A, dark: 0xB6B6B9, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x0065D2, dark: 0x81B9FF, contrastLight: 0x003E9C, contrastDark: 0xDEEDFF),
		localNickname: TranscriptTheme.pair(light: 0x006B3C, dark: 0x67D99A, contrastLight: 0x004F2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0x5B42A6, dark: 0xBCAAFF, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(
			light: 0xFFF1B8, dark: 0x5C4710, contrastLight: 0xFFE066, contrastDark: 0x634A00
		),
		highlightText: TranscriptTheme.pair(light: 0x202124, dark: 0xFFFFFF, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xE9E9EB, dark: 0x363638, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xD8ECFF, dark: 0x164A73, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xD70015, dark: 0xFF6961, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0xB00020, dark: 0xFF9A92, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xFFFFFF, dark: 0x1E1E1E, contrastLight: 0xFFFFFF, contrastDark: 0x000000)
	)
}

/** The GitHub Primer palette, light and dark.

 Primer's mid-tone grays and greens sit below the transcript's AA floor as
 shipped, so the timestamp and the green nickname are a step darker and
 brighter respectively than Primer names them. Everything else is Primer's
 own values. */
nonisolated extension TranscriptThemePalette {
	static let github = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xFFFFFF, dark: 0x0D1117, contrastLight: 0xFFFFFF, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x1F2328, dark: 0xE6EDF3, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x59636E, dark: 0x949BA3, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x5E6C77, dark: 0x9299A2, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x5C6672, dark: 0x9199A3, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x0966D4, dark: 0x509AF8, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x197A35, dark: 0x3FB950, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0x7D49DE, dark: 0xBC8CFF, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xFFF8C5, dark: 0x4D3A00, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x1F2328, dark: 0xE6EDF3, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xEAECEF, dark: 0x21262D, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xDDF4FF, dark: 0x0C2D6B, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xCF222E, dark: 0xF85149, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0xA40E26, dark: 0xFF7B72, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xF6F8FA, dark: 0x010409, contrastLight: 0xF6F8FA, contrastDark: 0x000000)
	)
}

/** The Tokyo Night palette with a day variant in its spirit.

 The dark side is Tokyo Night's own background, foreground and accents. The
 day side keeps the same hues against a light ground; upstream's day grays
 are quieter than the transcript's AA floor allows, so the secondary roles
 are a step stronger here. */
nonisolated extension TranscriptThemePalette {
	static let tokyoNight = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xE1E2E7, dark: 0x1A1B26, contrastLight: 0xE1E2E7, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x343B58, dark: 0xC0CAF5, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x4F587F, dark: 0x9BA6CE, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x4F5A82, dark: 0x9BA4CA, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x4F587F, dark: 0x9BA4CA, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x2959AA, dark: 0x7EA5F7, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x2D673C, dark: 0x9ECE6A, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0x6449AE, dark: 0xBB9AF7, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xFFE9A8, dark: 0x3B3E5C, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x343B58, dark: 0xC0CAF5, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xD2D4DE, dark: 0x24283B, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xC9D8F5, dark: 0x2C3A5E, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xA82446, dark: 0xF7768E, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0x8E2040, dark: 0xFF7E7E, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xDDE0E8, dark: 0x16161E, contrastLight: 0xDDE0E8, contrastDark: 0x000000)
	)
}

/** Atom's One Dark paired with One Light.

 Both sides are upstream's own values except where the transcript's AA floor
 asks for more: One's comments and its light green and blue sit below it, so
 those three roles are a step stronger here. */
nonisolated extension TranscriptThemePalette {
	static let oneDark = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xFAFAFA, dark: 0x282C34, contrastLight: 0xFAFAFA, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x383A42, dark: 0xABB2BF, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x636671, dark: 0xA6ACBA, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x66686F, dark: 0xA6AAB6, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x5F626B, dark: 0xA5AABA, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x2E61D4, dark: 0x63B0EF, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x33763A, dark: 0x98C379, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0xA626A4, dark: 0xD294E4, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xE5E5E6, dark: 0x3E4451, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x383A42, dark: 0xABB2BF, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xEDEDEF, dark: 0x2C313C, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xDCEAFC, dark: 0x28405C, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xC93A3A, dark: 0xE57E85, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0xCA1243, dark: 0xEA9398, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xECECEE, dark: 0x21252B, contrastLight: 0xECECEE, contrastDark: 0x000000)
	)
}

/** The Dracula palette with a light companion in its spirit.

 Dracula ships dark only, so the light side carries the same accents against
 a paper ground, darkened where the transcript's AA floor asks for it. The
 dark side is Dracula's own values except for the comment gray and the red,
 which sit below the floor as shipped. */
nonisolated extension TranscriptThemePalette {
	static let dracula = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xF8F8F2, dark: 0x282A36, contrastLight: 0xF8F8F2, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x282A36, dark: 0xF8F8F2, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x565A7A, dark: 0xB6B8D0, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x616388, dark: 0x9CA3D1, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x4C5070, dark: 0xA2A4C8, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x067180, dark: 0x8BE9FD, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x1C7631, dark: 0x50FA7B, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0x7E3BD1, dark: 0xBD93F9, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xF1FA8C, dark: 0x44475A, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x282A36, dark: 0xF8F8F2, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xE8E6D9, dark: 0x343642, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xD6E9F8, dark: 0x2E3A55, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xC92A2A, dark: 0xFF5555, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0xB31D28, dark: 0xEF80B4, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xEDEAE0, dark: 0x21222C, contrastLight: 0xEDEAE0, contrastDark: 0x000000)
	)
}

/** The Nord palette: Polar Night grounds with Snow Storm text, and the
 Snow Storm ground with Polar Night text for the light side.

 Nord's comment gray and its red read below the transcript's AA floor as
 shipped, so those roles are a step stronger here. The frost and aurora
 accents are otherwise Nord's own. */
nonisolated extension TranscriptThemePalette {
	static let nord = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xECEFF4, dark: 0x2E3440, contrastLight: 0xECEFF4, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x2E3440, dark: 0xECEFF4, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x4C566A, dark: 0xACB4C4, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x565D6B, dark: 0xABB2C3, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x555D74, dark: 0xAAB2C3, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x2A6380, dark: 0x88C0D0, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x41662A, dark: 0xA3BE8C, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0x794F73, dark: 0xC5A9C1, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xD8DEE9, dark: 0x4C566A, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x2E3440, dark: 0xECEFF4, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xD8DEE9, dark: 0x3B4252, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xC9D9E8, dark: 0x334659, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xA93A46, dark: 0xD68A95, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0x9A3412, dark: 0xDDA593, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xD8DEE9, dark: 0x242933, contrastLight: 0xD8DEE9, contrastDark: 0x000000)
	)
}

/** The Solarized palette by Ethan Schoonover, carrying its designed pair:
 cream grounds with slate text in light mode, deep blue grounds with
 gray-green text in dark mode.

 Solarized's charm is its low-contrast mid-tones, which is also what keeps
 several of them below the transcript's AA floor as shipped: the body text,
 the timestamps, the blue link and the red and orange markers are all a step
 stronger here, in the same hues. */
nonisolated extension TranscriptThemePalette {
	static let solarized = TranscriptThemePalette(
		background: TranscriptTheme.pair(light: 0xFDF6E3, dark: 0x002B36, contrastLight: 0xFDF6E3, contrastDark: 0x000000),
		primaryText: TranscriptTheme.pair(light: 0x576D75, dark: 0x88A0A9, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		secondaryText: TranscriptTheme.pair(light: 0x566C72, dark: 0x93A1A1, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		timestampText: TranscriptTheme.pair(light: 0x596D75, dark: 0x86A0AA, contrastLight: 0x3A3A3C, contrastDark: 0xEBEBEF),
		eventText: TranscriptTheme.pair(light: 0x5B6D76, dark: 0x849EA8, contrastLight: 0x2C2C2E, contrastDark: 0xEBEBF0),
		link: TranscriptTheme.pair(light: 0x1D6DB2, dark: 0x3A9BDC, contrastLight: 0x003E9C, contrastDark: 0xDFEDFF),
		localNickname: TranscriptTheme.pair(light: 0x4F6F00, dark: 0x859900, contrastLight: 0x004E2B, contrastDark: 0xC4F7DA),
		remoteNickname: TranscriptTheme.pair(light: 0xC42B6B, dark: 0xE45DA6, contrastLight: 0x3B2A80, contrastDark: 0xEEE9FF),
		highlightBackground: TranscriptTheme.pair(light: 0xEEE8D5, dark: 0x073642, contrastLight: 0xFFE066, contrastDark: 0x634A00),
		highlightText: TranscriptTheme.pair(light: 0x4C6067, dark: 0x93A1A1, contrastLight: 0x000000, contrastDark: 0xFFFFFF),
		bubbleIncoming: TranscriptTheme.pair(light: 0xF4EBD2, dark: 0x062A35, contrastLight: 0xDCDCDE, contrastDark: 0x48484A),
		bubbleOutgoing: TranscriptTheme.pair(light: 0xE6F1F8, dark: 0x051E27, contrastLight: 0xC3E1FF, contrastDark: 0x1A5080),
		unreadMarker: TranscriptTheme.pair(light: 0xC62E2B, dark: 0xEE6A6E, contrastLight: 0xA30010, contrastDark: 0xFF8A80),
		failure: TranscriptTheme.pair(light: 0xB03A0E, dark: 0xE4741C, contrastLight: 0x8B0016, contrastDark: 0xFFE6E4),
		chromeBackground: TranscriptTheme.pair(light: 0xEEE8D5, dark: 0x073642, contrastLight: 0xEEE8D5, contrastDark: 0x000000)
	)
}
