@testable import Glasstual
import Testing

/// The two attributed-text values a remote peer can steer — a link's scheme
/// and its combining marks — are filtered at the renderer boundary.
@Suite("Log renderer safety")
@MainActor
struct TranscriptRendererSafetyTests {
	/// The allowlist the settings describe right now.
	private func currentRules() -> LinkSchemeRules {
		LinkSchemeRules(
			permitsAnyScheme: SettingsKeys.LinkSchemes.permitAny.value,
			permittedSchemes: Set(SettingsKeys.LinkSchemes.permittedDefault.value)
				.union(SettingsKeys.LinkSchemes.permitted.value)
		)
	}

	@Test(
		"Ordinary link schemes render as anchors",
		arguments: [
			"https://example.com/a",
			"http://example.com/a",
			"HTTPS://example.com/a",
			"xmpp:user@example.com",
			"magnet:?xt=urn:btih:abc",
		]
	)
	func permittedSchemesRender(location: String) {
		#expect(currentRules().permits(link: location))
	}

	/// `LinkParser`'s permitted set is user-configurable, so the native renderer
	/// keeps an unconditional denylist as well.
	@Test(
		"Scripting and local schemes never reach an href",
		arguments: [
			"javascript:alert(1)",
			"JavaScript:alert(1)",
			"data:text/html;base64,PHNjcmlwdD4=",
			"vbscript:msgbox(1)",
			"blob:https://example.com/abc",
			"about:blank",
			"file:///etc/passwd",
			"smb://example.com/share",
		]
	)
	func refusedSchemesDoNotRender(location: String) {
		#expect(currentRules().permits(link: location) == false)
	}

	@Test(
		"A location without a usable scheme is refused",
		arguments: [
			"",
			"example.com/a",
			"/etc/passwd",
			"//example.com/a",
			"1http://example.com",
			"has space:whatever",
		]
	)
	func schemelessLocationsAreRefused(location: String) {
		#expect(currentRules().permits(link: location) == false)
	}

	/// An invalid pattern would make the filter a silent no-op, which is
	/// indistinguishable from a working one without this.
	@Test("Stacked combining marks are collapsed")
	func zalgoTextIsStripped() {
		let zalgo = "h\u{0300}\u{0301}\u{0302}\u{0303}e\u{0304}\u{0305}\u{0306}llo"
		let stripped = TranscriptRenderer.strippingDangerousUnicodeCharacters(zalgo)

		#expect(stripped != zalgo)
		#expect(stripped.contains("\u{FFFD}"))
		#expect(stripped.unicodeScalars.contains { $0.properties.isDiacritic } == false)
	}

	@Test("Text with fewer than three marks in a row is left alone")
	func ordinaryAccentsSurvive() {
		let accented = "cafe\u{0301} nai\u{0308}ve"
		#expect(TranscriptRenderer.strippingDangerousUnicodeCharacters(accented) == accented)
	}

	@Test("Zero-width highlights never access an end index", arguments: ["$", "^", "(?=a)", "["], ["a", "\u{02}"])
	func zeroWidthHighlightsAreIgnored(pattern: String, source: String) {
		let body = TranscriptRenderer.renderNativeBody(source, withAttributes: TranscriptRenderOptions(
			lineType: .privateMessage,
			highlightKeywords: [pattern],
			textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
		), members: [])

		#expect(body.isHighlight == false)
		#expect(body.runs.allSatisfy { $0.traits.contains(.highlighted) == false })
	}

	@Test("A zero-width first match does not hide a later nonempty highlight")
	func nonemptyMatchAfterZeroWidthStillHighlights() {
		let body = TranscriptRenderer.renderNativeBody("ba", withAttributes: TranscriptRenderOptions(
			lineType: .privateMessage,
			highlightKeywords: ["a*"],
			textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
		), members: [])

		#expect(body.isHighlight)
		#expect(body.runs == [TranscriptTextRun(text: "b"), TranscriptTextRun(text: "a", traits: .highlighted)])
	}

	@Test("A regular expression match inside a link does not hide a later plain match")
	func laterMatchOutsideLinkHighlights() {
		let body = TranscriptRenderer.renderNativeBody("see https://foo.example/ then foo", withAttributes: TranscriptRenderOptions(
			renderLinks: true,
			lineType: .privateMessage,
			highlightKeywords: ["foo"],
			textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
		), members: [])

		#expect(body.isHighlight)
		let highlighted = body.runs.filter { $0.traits.contains(.highlighted) }
		#expect(highlighted.map(\.text) == ["foo"])
		#expect(body.runs.last?.traits.contains(.highlighted) == true)
	}

	@Test("A regular expression match inside an excluded keyword does not hide a later one")
	func laterMatchOutsideExclusionHighlights() {
		let body = TranscriptRenderer.renderNativeBody("foobar and foo", withAttributes: TranscriptRenderOptions(
			lineType: .privateMessage,
			highlightKeywords: ["foo"],
			excludedKeywords: ["foobar"],
			textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
		), members: [])

		#expect(body.isHighlight)
		#expect(body.runs.last == TranscriptTextRun(text: "foo", traits: .highlighted))
	}

	@Test("A pattern that backtracks without end is given up, and the next pattern still matches", .timeLimit(.minutes(1)))
	func runawayPatternIsGivenUp() {
		func isHighlight(_ keywords: [String]) -> Bool {
			TranscriptRenderer.renderNativeBody(
				String(repeating: "a", count: 200) + "b",
				withAttributes: TranscriptRenderOptions(
					lineType: .privateMessage,
					highlightKeywords: keywords,
					textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
				),
				members: []
			).isHighlight
		}

		#expect(isHighlight(["(a+)+$"]) == false)
		#expect(isHighlight(["(a+)+$", "a+b"]))
	}

	@Test("A regular expression match past the matched-length cap is ignored")
	func matchBeyondTheCapIsIgnored() {
		let padding = String(repeating: "x", count: TranscriptHighlightExpressions.maximumMatchedLength + 10)
		let body = TranscriptRenderer.renderNativeBody(padding + " foo", withAttributes: TranscriptRenderOptions(
			lineType: .privateMessage,
			highlightKeywords: ["foo"],
			textPolicy: TranscriptTextRules(highlightMatchingMethod: .regularExpression)
		), members: [])

		#expect(body.isHighlight == false)
	}
}
