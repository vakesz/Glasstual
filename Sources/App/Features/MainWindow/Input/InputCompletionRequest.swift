// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

enum CompletionKind: Sendable {
	case nickname
	case channelName
	case command
}

struct CompletionRequest {
	let kind: CompletionKind
	let searchPattern: String
	let prefix: String
	let isAtStart: Bool
	let searchRange: NSRange
	var suffixRange: NSRange
	let originalSuffix: String

	/// `channelPrefixes` are what a channel name starts with on the server the
	/// text is for (`CHANTYPES`).
	init?(textValue: String, selection: NSRange, channelPrefixes: [String], settings: InputCompletionSettings) {
		guard selection.location != NSNotFound else {
			return nil
		}

		let text = textValue as NSString
		var searchStart = 0

		if selection.location > 0 {
			for index in stride(from: selection.location - 1, through: 0, by: -1) {
				let character = text.character(at: index)

				if InputCompletionDelimiters.isWordDelimiter(character) {
					searchStart = index + 1
					break
				}
			}
		}

		let range = NSRange(location: searchStart, length: selection.location - searchStart)
		var pattern = text.substring(with: range)
		let atStart = searchStart == 0
		let resolvedKind: CompletionKind
		let resolvedPrefix: String

		if atStart, pattern.hasPrefix("/") {
			resolvedKind = .command
			resolvedPrefix = "/"
			pattern.removeFirst()
		} else if pattern.hasPrefix("@") {
			resolvedKind = .nickname
			resolvedPrefix = "@"
			pattern.removeFirst()
		} else if channelPrefixes.contains(where: pattern.hasPrefix) {
			resolvedKind = .channelName
			resolvedPrefix = ""
		} else {
			resolvedKind = .nickname
			resolvedPrefix = ""
		}

		let completionSuffixRange = Self.completionSuffixRange(
			in: text,
			selection: selection,
			kind: resolvedKind,
			settings: settings
		)

		kind = resolvedKind
		searchPattern = pattern
		prefix = resolvedPrefix
		isAtStart = atStart
		searchRange = range
		suffixRange = completionSuffixRange
		originalSuffix = completionSuffixRange.length == 0 ? "" : text.substring(with: completionSuffixRange)
	}

	private static func completionSuffixRange(
		in text: NSString,
		selection: NSRange,
		kind: CompletionKind,
		settings: InputCompletionSettings
	) -> NSRange {
		guard selection.length == 0 else {
			return selection
		}

		let start = selection.location
		var range = NSRange(location: start, length: 0)

		let preferredSuffix = settings.suffix

		if kind == .nickname, preferredSuffix.isEmpty == false {
			let searchRange = NSRange(location: start, length: text.length - start)
			let suffixRange = text.range(of: preferredSuffix, options: [], range: searchRange)

			/* The suffix has to sit near the caret to belong to the word being
			 completed; the search itself runs to the end of the field. */
			if suffixRange.location != NSNotFound,
			   suffixRange.location - start < maximumSuffixDistance
			{
				let beforeSuffix = NSRange(location: start, length: suffixRange.location - start)
				/* A line break between the caret and the suffix ends the word
				 just as a space does. */
				let whitespace = text.rangeOfCharacter(
					from: .whitespacesAndNewlines,
					options: [],
					range: beforeSuffix
				)

				if whitespace.location == NSNotFound {
					range.length = NSMaxRange(suffixRange) - start
				}
			}
		}

		if range.length == 0, settings.cutsForward, start < text.length {
			for index in start ..< text.length where InputCompletionDelimiters.isSuffixDelimiter(text.character(at: index)) {
				range.length = index - start
				return range
			}

			range.length = text.length - start
		}

		return range
	}

	/// How far past the caret the preferred suffix may be found and still be
	/// treated as the suffix of the word being completed.
	private static let maximumSuffixDistance = 30
}

/** What ends the word the caret sits in.

 A line break is one. Option-Return puts a newline in the field, and with only
 `whitespaces` the scan ran straight past it into the line above: a second line
 beginning with `/` was read as starting at the field's start and completed as
 a command, and a nickname on the previous line was offered as the word being
 typed. */
nonisolated enum InputCompletionDelimiters {
	/// U+002C COMMA, which separates nicknames the user is addressing.
	private static let comma: UniChar = 0x2C
	/// U+003A COLON, the customary suffix after an addressed nickname.
	private static let colon: UniChar = 0x3A

	static func isWordDelimiter(_ character: UniChar) -> Bool {
		(CharacterSet.whitespacesAndNewlines as NSCharacterSet).characterIsMember(character)
			|| character == comma
	}

	static func isSuffixDelimiter(_ character: UniChar) -> Bool {
		isWordDelimiter(character) || character == colon
	}
}
