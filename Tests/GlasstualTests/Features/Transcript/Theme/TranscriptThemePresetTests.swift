// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The shipped preset themes: one stored document each, held to the same
/// validity and contrast floors as a hand-built theme.
@Suite("Transcript theme presets")
struct TranscriptThemePresetTests {
	@Test("Every preset round-trips through the stored document format")
	func presetsRoundTrip() throws {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .xml
		for preset in TranscriptThemePreset.allCases {
			let data = try encoder.encode(preset.theme())
			#expect(try TranscriptTheme.decoded(from: data) == preset.theme())
		}
	}

	@Test("Applying a preset changes the colours and the name alone", arguments: TranscriptThemePreset.allCases)
	func applyingChangesColorsOnly(_ preset: TranscriptThemePreset) {
		var customized = TranscriptTheme.bubbles
		customized.name = "Mine"
		customized.fontName = "Menlo"
		customized.fontSize = 17
		customized.timestampFormat = "%H.%M"
		customized.nicknameFormat = "<%n>"
		customized.lineSpacing = 5
		customized.messageSpacing = 9
		customized.horizontalPadding = 21

		let applied = preset.applying(to: customized)

		#expect(applied.isValid)
		#expect(applied.name == preset.storedName(for: customized.layout))
		#expect(applied.palette == preset.theme().palette)
		var expected = customized
		expected.name = applied.name
		expected.palette = applied.palette
		#expect(applied == expected)
	}

	/// The default colours are no theme of their own: a theme that takes them
	/// is Lines or Bubbles again, by its layout.
	@Test("The default colours keep the Lines and Bubbles names")
	func standardKeepsTheShippedNames() {
		#expect(TranscriptThemePreset.standard.theme() == .lines)

		var customized = TranscriptTheme.bubbles
		customized.name = "Mine"
		customized.palette = TranscriptThemePreset.nord.theme().palette

		#expect(TranscriptThemePreset.standard.applying(to: customized) == .bubbles)
	}
}

/// Every preset palette against the grounds it draws on, held to the same
/// floors as the default palette: AA in normal mode, AAA once increased
/// contrast is asked for.
@Suite("Preset palette contrast")
struct TranscriptThemePresetContrastTests {
	private typealias Role = (name: String, color: KeyPath<TranscriptThemePalette, AdaptiveTranscriptColor>)

	private let textRoles: [Role] = [
		("primaryText", \.primaryText),
		("secondaryText", \.secondaryText),
		("timestampText", \.timestampText),
		("eventText", \.eventText),
		("link", \.link),
		("localNickname", \.localNickname),
		("remoteNickname", \.remoteNickname),
		("failure", \.failure),
	]

	/** The transcript draws every text role on the page and, in bubble layouts,
	 on both bubble grounds, so each role is held to the floor on all three.
	 Highlighted text stands on the highlight, so it is measured against that. */
	@Test(
		"Every preset text role clears the floor on the page and both bubble grounds",
		arguments: TranscriptThemePreset.allCases
	)
	func presetTextRolesClearContrastOnEveryGround(_ preset: TranscriptThemePreset) {
		let palette = preset.theme().palette
		let grounds: [(name: String, color: KeyPath<TranscriptThemePalette, AdaptiveTranscriptColor>)] = [
			("page", \.background),
			("incoming bubble", \.bubbleIncoming),
			("outgoing bubble", \.bubbleOutgoing),
		]
		for increasesContrast in [false, true] {
			let floor = increasesContrast ? 7.0 : 4.5
			for isDark in [false, true] {
				let highlight = palette.highlightText.resolved(isDark: isDark, increasesContrast: increasesContrast)
					.contrastRatio(against: palette.highlightBackground.resolved(
						isDark: isDark, increasesContrast: increasesContrast
					))
				#expect(highlight >= floor, "\(preset.rawValue) highlightText \(isDark ? "dark" : "light"): \(highlight)")
				for ground in grounds {
					let resolvedGround = palette[keyPath: ground.color]
						.resolved(isDark: isDark, increasesContrast: increasesContrast)
					for role in textRoles {
						let ratio = palette[keyPath: role.color]
							.resolved(isDark: isDark, increasesContrast: increasesContrast)
							.contrastRatio(against: resolvedGround)
						let mode = "\(isDark ? "dark" : "light")\(increasesContrast ? " high-contrast" : "")"
						#expect(ratio >= floor, "\(preset.rawValue) \(role.name) on the \(mode) \(ground.name): \(ratio)")
					}
				}
			}
		}
	}
}
