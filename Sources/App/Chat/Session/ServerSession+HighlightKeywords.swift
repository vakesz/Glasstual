// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The keywords a line is matched against.
extension ServerSession {
	/// The keyword lists a printed line carries: the user's, plus whatever the
	/// connection's own highlight conditions add for `conversation`.
	func highlightKeywordLists(
		for conversation: Conversation?,
		lineType: ChatLineKind,
		memberType: ChatLineMemberKind
	) -> (exclude: [String]?, match: [String]?) {
		guard LinePresentationPolicy.allowsHighlightMatching(
			conversationExists: conversation != nil,
			ignoresHighlights: conversation?.config.ignoreHighlights ?? false,
			lineType: lineType,
			memberType: memberType
		), let conversation else {
			return (nil, nil)
		}

		var excluded = environment.settings.highlightExcludeKeywords
		var matches = environment.settings.highlightMatchKeywords
		if environment.settings.highlightMatchingMethod != .regularExpression,
		   environment.settings.highlightCurrentNickname
		{
			appendIfMissing(userNickname, to: &matches)
		}
		for condition in config.highlightList {
			if let conversationIdentifier = condition.matchChannelId,
			   !conversationIdentifier.isEmpty,
			   conversationIdentifier != conversation.uniqueIdentifier
			{
				continue
			}
			if condition.matchIsExcluded {
				appendIfMissing(condition.matchKeyword, to: &excluded)
			} else {
				appendIfMissing(condition.matchKeyword, to: &matches)
			}
		}
		return (excluded, matches)
	}

	private func appendIfMissing(_ value: String, to values: inout [String]) {
		if !values.contains(value) {
			values.append(value)
		}
	}
}
