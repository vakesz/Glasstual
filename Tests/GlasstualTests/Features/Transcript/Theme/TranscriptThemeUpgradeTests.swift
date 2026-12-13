// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a version-5 theme document becomes: the new defaults reach exactly
/// the values the reader never chose.
@Suite("Transcript theme upgrade")
struct TranscriptThemeUpgradeTests {
	/// `theme` as a version-5 build wrote it: its formats and palette as given,
	/// under version 5.
	private static func version5Document(_ theme: TranscriptTheme) throws -> Data {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .xml
		var document = try #require(
			PropertyListSerialization.propertyList(from: encoder.encode(theme), format: nil) as? [String: Any]
		)
		document["formatVersion"] = 5
		return try PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0)
	}

	/// A shipped theme as version 5 shipped it.
	private static func formerlyShipped(_ theme: TranscriptTheme) -> TranscriptTheme {
		var former = theme
		former.timestampFormat = TranscriptThemeUpgrade.formerTimestampFormat
		former.nicknameFormat = TranscriptThemeUpgrade.formerNicknameFormat
		if former.palette == TranscriptTheme.defaultPalette {
			former.palette = TranscriptThemeUpgrade.formerDefaultPalette
		}
		return former
	}

	@Test("The new defaults are the reader's short time, no mode symbol and the mention tint")
	func newDefaults() {
		#expect(TranscriptTheme.lines.timestampFormat == DateFormatting.localizedTimeToken)
		#expect(TranscriptTheme.lines.nicknameFormat == "%n:")
		#expect(TranscriptTheme.defaultPalette.highlightBackground.system == .mentionTint)
		#expect(TranscriptThemeUpgrade.formerDefaultPalette.highlightBackground.system == .findHighlight)
	}

	@Test("An untouched shipped theme takes every new default", arguments: [
		TranscriptTheme.lines, .bubbles, TranscriptThemePreset.nord.theme(), TranscriptThemePreset.classic.theme(),
	])
	func untouchedShippedThemeUpgrades(theme: TranscriptTheme) throws {
		let decoded = try TranscriptTheme.decoded(from: Self.version5Document(Self.formerlyShipped(theme)))

		#expect(decoded == theme)
	}

	@Test("An edited theme keeps its formats and takes the new default palette")
	func editedThemeKeepsFormats() throws {
		var edited = Self.formerlyShipped(.bubbles)
		edited.fontSize = 15

		let decoded = try TranscriptTheme.decoded(from: Self.version5Document(edited))

		#expect(decoded.timestampFormat == TranscriptThemeUpgrade.formerTimestampFormat)
		#expect(decoded.nicknameFormat == TranscriptThemeUpgrade.formerNicknameFormat)
		#expect(decoded.palette == TranscriptTheme.defaultPalette)
		#expect(decoded.fontSize == 15)
		#expect(decoded.formatVersion == TranscriptTheme.currentFormatVersion)
	}

	@Test("A format of the reader's own is kept")
	func chosenFormatIsKept() throws {
		var chosen = Self.formerlyShipped(.lines)
		chosen.timestampFormat = "[%H:%M]"

		let decoded = try TranscriptTheme.decoded(from: Self.version5Document(chosen))

		#expect(decoded.timestampFormat == "[%H:%M]")
		#expect(decoded.nicknameFormat == TranscriptThemeUpgrade.formerNicknameFormat)
	}

	@Test("A palette with a colour of the reader's own is kept")
	func chosenPaletteIsKept() throws {
		var chosen = Self.formerlyShipped(.lines)
		chosen.palette.link.light = TranscriptThemeColor(red: 0.5, green: 0.1, blue: 0.1)

		let decoded = try TranscriptTheme.decoded(from: Self.version5Document(chosen))

		#expect(decoded.palette == chosen.palette)
		#expect(decoded.palette.highlightBackground.system == .findHighlight)
	}

	/// A version-5 Classic palette is the preset someone chose, not the
	/// colours an older default stored.
	@Test("A version-5 Classic palette stays Classic")
	func version5ClassicStaysClassic() throws {
		var classic = Self.formerlyShipped(.lines)
		classic.palette = .classic

		let decoded = try TranscriptTheme.decoded(from: Self.version5Document(classic))

		#expect(decoded.palette == .classic)
	}
}
