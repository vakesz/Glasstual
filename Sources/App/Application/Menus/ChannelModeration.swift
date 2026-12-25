// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The channel moderation commands that remove someone, which is why each one
/// asks before it acts.
enum ChannelModeration {
	case kick
	case ban
	case banAccount
	case kickban

	func title(members: String, channel: String) -> String {
		switch self {
		case .kick: String(localized: .Prompts.moderationKickTitle(members, channel))
		case .ban: String(localized: .Prompts.moderationBanTitle(members, channel))
		case .banAccount: String(localized: .Prompts.moderationBanAccountTitle(members, channel))
		case .kickban: String(localized: .Prompts.moderationKickbanTitle(members, channel))
		}
	}

	var body: String {
		switch self {
		case .kick: String(localized: .Prompts.moderationKickBody)
		case .ban, .kickban: String(localized: .Prompts.moderationBanBody)
		case .banAccount: String(localized: .Prompts.moderationBanAccountBody)
		}
	}

	var button: String {
		switch self {
		case .kick: String(localized: .Prompts.moderationKickButton)
		case .ban: String(localized: .Prompts.moderationBanButton)
		case .banAccount: String(localized: .Prompts.moderationBanAccountButton)
		case .kickban: String(localized: .Prompts.moderationKickbanButton)
		}
	}

	/// The word the confirming button is typed as in the conversation.
	var keyword: PromptKeyword {
		switch self {
		case .kick: .kick
		case .ban: .ban
		case .banAccount: .banAccount
		case .kickban: .kickban
		}
	}

	/** The confirmation. Removing someone is destructive and not what the
	 reader is asked about by reflex, so no button is on Return and Escape
	 cancels. */
	func request(members: String, channel: String) -> AlertRequest {
		var request = AlertRequest(
			title: title(members: members, channel: channel),
			body: body,
			defaultButton: button,
			alternateButton: PromptStrings.Action.cancel,
			destructiveButton: .default,
			keywords: [.default: keyword, .alternate: .cancel]
		)
		request.accessibilityIdentifier = AccessibilityIdentifier.moderationConfirmation
		return request
	}
}
