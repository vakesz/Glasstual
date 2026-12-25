// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Input completion word boundaries")
@MainActor
struct InputCompletionRequestTests {
	private static let lineFeed: UniChar = 0x0A
	private static let carriageReturn: UniChar = 0x0D
	private static let space: UniChar = 0x20
	private static let comma: UniChar = 0x2C
	private static let colon: UniChar = 0x3A
	private static let letterA: UniChar = 0x61

	private static func settings(suffix: String = "", cutsForward: Bool = false) -> InputCompletionSettings {
		InputCompletionSettings(
			suffix: suffix,
			omitsWhitespace: false,
			cutsForward: cutsForward,
			includesDeveloperCommands: false
		)
	}

	/** The regression. Option-Return puts a newline in the field; with only
	 `CharacterSet.whitespaces` the scan for the start of the word ran straight
	 through it into the line above, so a second line beginning with `/` was
	 read as starting at the field's start and completed as a command. */
	@Test("A line break ends the word the caret is in")
	func lineBreaksAreWordDelimiters() {
		#expect(InputCompletionDelimiters.isWordDelimiter(Self.lineFeed))
		#expect(InputCompletionDelimiters.isWordDelimiter(Self.carriageReturn))
	}

	@Test("Spaces and commas still end a word, letters do not")
	func establishedDelimitersAreUnchanged() {
		#expect(InputCompletionDelimiters.isWordDelimiter(Self.space))
		#expect(InputCompletionDelimiters.isWordDelimiter(Self.comma))
		#expect(InputCompletionDelimiters.isWordDelimiter(Self.letterA) == false)
	}

	@Test("A word is a channel when it starts with a prefix the server advertised")
	func channelPrefixesComeFromTheServer() throws {
		func kind(channelPrefixes: [String]) throws -> CompletionKind {
			try #require(CompletionRequest(
				textValue: "see &lo",
				selection: NSRange(location: 7, length: 0),
				channelPrefixes: channelPrefixes,
				settings: Self.settings()
			)).kind
		}

		#expect(try kind(channelPrefixes: ["#", "&"]) == .channelName)
		#expect(try kind(channelPrefixes: ["#"]) == .nickname)
	}

	@Test("The rest of the word after the caret is replaced only when the settings say so")
	func replacedTextFollowsTheSettings() throws {
		func replaced(_ settings: InputCompletionSettings) throws -> NSRange {
			try #require(CompletionRequest(
				textValue: "alice: hello",
				selection: NSRange(location: 2, length: 0),
				channelPrefixes: ["#"],
				settings: settings
			)).suffixRange
		}

		#expect(try replaced(Self.settings()) == NSRange(location: 2, length: 0))
		#expect(try replaced(Self.settings(cutsForward: true)) == NSRange(location: 2, length: 3))
		#expect(try replaced(Self.settings(suffix: ": ")) == NSRange(location: 2, length: 5))
	}

	@Test("The suffix boundary is the word boundary plus the colon")
	func suffixDelimitersExtendWordDelimiters() {
		#expect(InputCompletionDelimiters.isSuffixDelimiter(Self.colon))
		#expect(InputCompletionDelimiters.isSuffixDelimiter(Self.lineFeed))
		#expect(InputCompletionDelimiters.isSuffixDelimiter(Self.space))
		#expect(InputCompletionDelimiters.isSuffixDelimiter(Self.letterA) == false)
	}
}
