// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The message tags of one line, with the two the session reads by name pulled
/// out of them.
nonisolated struct ParsedMessageTags: Sendable, Equatable {
	let tags: [String: String]
	let messageIdentifier: String?
	let senderAccount: String?

	init(tags: [String: String]) {
		self.tags = tags
		messageIdentifier = tags["msgid"]?.nonEmpty
		senderAccount = tags["account"]?.nonEmpty
	}
}

nonisolated enum MessageTagParser {
	/// IRCv3 message-tags caps the tag section at 8191 bytes, counting the
	/// leading `@` and the space that ends it. Anything longer is a server
	/// that is not playing by the rules, so its tags are dropped rather than
	/// parsed into an unbounded dictionary.
	static let maximumSectionLength = 8191

	/// What the cap leaves for the tags themselves, without the `@` and the
	/// space. This parser is handed the section with both taken off.
	static let maximumSectionContentLength = maximumSectionLength - 2

	/// - Parameter section: The tags between the `@` and the space.
	static func parsedTags(fromSection section: String) -> ParsedMessageTags {
		guard section.utf8.count <= maximumSectionContentLength else {
			return ParsedMessageTags(tags: [:])
		}

		var tags: [String: String] = [:]

		for component in section.unicodeScalars.split(separator: ";", omittingEmptySubsequences: true) {
			if let equals = component.firstIndex(of: "=") {
				let value = component[component.index(after: equals)...]

				tags[String(component[..<equals])] = MessageTagValue.unescaped(value)
			} else {
				tags[String(component)] = ""
			}
		}

		return ParsedMessageTags(tags: tags)
	}
}
