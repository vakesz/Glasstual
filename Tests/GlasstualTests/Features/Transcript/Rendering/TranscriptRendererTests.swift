// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Log renderer")
struct TranscriptRendererTests {
	@Test("Rendering strips the control characters and keeps the effect they opened")
	func attributedRenderingRemovesControlCharactersAndPreservesEffects() throws {
		let bold = String(UnicodeScalar(UInt8(TextFormatterControlCharacter.bold)))
		let source = "plain \(bold)bold\(bold) plain"
		let font = try #require(NSFont(name: "Helvetica", size: 13))

		let rendered = TranscriptFormattedText.render(
			source,
			with: TranscriptFormattingAttributes(preferredFont: font)
		)

		#expect(rendered.string == "plain bold plain")

		let boldRange = (rendered.string as NSString).range(of: "bold")

		#expect(rendered.attribute(
			NSAttributedString.Key(TextFormatterAttributeName.boldAttributeName.rawValue),
			at: boldRange.location,
			effectiveRange: nil
		) as? Bool == true)

		let trailingRange = (rendered.string as NSString).range(of: "plain", options: .backwards)

		#expect(rendered.attribute(
			NSAttributedString.Key(TextFormatterAttributeName.boldAttributeName.rawValue),
			at: trailingRange.location,
			effectiveRange: nil
		) == nil)
	}

	@Test("Colour sequences and the reset control delimit one attributed run")
	func attributedRenderingAppliesColorUntilReset() throws {
		let color = String(UnicodeScalar(UInt8(TextFormatterControlCharacter.colorDigit)))
		let reset = String(UnicodeScalar(UInt8(TextFormatterControlCharacter.terminator)))
		let font = try #require(NSFont(name: "Helvetica", size: 13))
		let rendered = TranscriptFormattedText.render(
			"\(color)04red\(reset) plain",
			with: TranscriptFormattingAttributes(preferredFont: font)
		)

		#expect(rendered.string == "red plain")

		let colorKey = NSAttributedString.Key(
			TextFormatterAttributeName.foregroundColorAttributeName.rawValue
		)
		let redRange = (rendered.string as NSString).range(of: "red")
		let plainRange = (rendered.string as NSString).range(of: "plain")

		#expect((rendered.attribute(colorKey, at: redRange.location, effectiveRange: nil) as? NSNumber)?.intValue == 4)
		#expect(rendered.attribute(colorKey, at: plainRange.location, effectiveRange: nil) == nil)
	}

	/// The parser carries channels, not a colour, so each renderer builds it.
	@Test("A hexadecimal colour is drawn as the colour it names")
	func hexadecimalColourIsDrawn() throws {
		let line = "\u{04}FF0000red"
		let expected = MircColorChannels(red: 1, green: 0, blue: 0).color

		let body = TranscriptRenderer.renderNativeBody(line, withAttributes: TranscriptRenderOptions(), members: [])
		let component = try #require(TranscriptThemeColor(expected))
		#expect(body.runs == [TranscriptTextRun(text: "red", foreground: .rgb(component))])

		let rendered = TranscriptFormattedText.render(line, with: TranscriptFormattingAttributes())
		let formatterKey = NSAttributedString.Key(
			TextFormatterAttributeName.foregroundColorAttributeName.rawValue
		)
		#expect(rendered.attribute(formatterKey, at: 0, effectiveRange: nil) as? NSColor == expected)
		#expect(rendered.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == expected)
	}

	@Test("Leading paired formatting toggles cancel before any text", arguments: [
		"\u{02}", "\u{1D}", "\u{16}", "\u{11}", "\u{1E}", "\u{1F}",
	])
	func leadingPairedTogglesCancel(control: String) {
		let body = TranscriptRenderer.renderNativeBody(
			control + control + "plain", withAttributes: TranscriptRenderOptions(), members: []
		)
		#expect(body.runs == [TranscriptTextRun(text: "plain")])
	}

	@Test("Leading color resets clear both colors before any text", arguments: [
		"\u{03}04,02\u{03}",
		"\u{04}FF0000,0000FF\u{04}",
		"\u{03}04,02\u{0F}",
		"\u{03}04,02\u{03}99,99",
	])
	func leadingColorResetsClearBothColors(controls: String) {
		let body = TranscriptRenderer.renderNativeBody(
			controls + "plain", withAttributes: TranscriptRenderOptions(), members: []
		)
		#expect(body.runs == [TranscriptTextRun(text: "plain")])
	}

	@Test("A foreground-only change retains the preceding background at offset zero")
	func leadingForegroundChangeRetainsBackground() {
		let body = TranscriptRenderer.renderNativeBody(
			"\u{03}04,02\u{03}03plain", withAttributes: TranscriptRenderOptions(), members: []
		)
		#expect(body.runs == [TranscriptTextRun(text: "plain", foreground: .palette(3), background: .palette(2))])
	}

	/// Naming more than ten people in over three quarters of the text is spam.
	@Test("A message that lists nicknames is neither flagged nor drawn as a highlight", arguments: [
		(10, true, true), (11, true, false), (11, false, true),
	])
	func highlightSpam(mentions: Int, detectsSpam: Bool, isHighlight: Bool) {
		let body = TranscriptRenderer.renderNativeBody(
			"look " + Array(repeating: "alice", count: mentions).joined(separator: " "),
			withAttributes: TranscriptRenderOptions(
				lineType: .privateMessage,
				highlightKeywords: ["look"],
				textPolicy: TranscriptTextRules(detectsHighlightSpam: detectsSpam)
			),
			members: [RenderedMember(nickname: "alice")]
		)

		#expect(body.isHighlight == isHighlight)
		#expect(body.runs.contains { $0.traits.contains(.highlighted) } == isHighlight)
	}

	@Test("Formatting splits retain the complete channel and canonical nickname targets")
	func formattedAnnotationsKeepCompleteTargets() {
		let body = TranscriptRenderer.renderNativeBody(
			"@a\u{02}LI\u{02}ce #sw\u{1D}IF\u{1D}t",
			withAttributes: TranscriptRenderOptions(lineType: .privateMessage),
			members: [RenderedMember(nickname: "Alice")]
		)
		#expect(body.plainText == "@aLIce #swIFt")
		#expect(body.mentionedNicknames == ["Alice"])
		#expect(body.runs == [
			TranscriptTextRun(text: "@"),
			TranscriptTextRun(text: "a", action: .nickname("Alice")),
			TranscriptTextRun(text: "LI", traits: .bold, action: .nickname("Alice")),
			TranscriptTextRun(text: "ce", action: .nickname("Alice")),
			TranscriptTextRun(text: " "),
			TranscriptTextRun(text: "#sw", action: .channel("#swIFt")),
			TranscriptTextRun(text: "IF", traits: .italic, action: .channel("#swIFt")),
			TranscriptTextRun(text: "t", action: .channel("#swIFt")),
		])
	}
}
