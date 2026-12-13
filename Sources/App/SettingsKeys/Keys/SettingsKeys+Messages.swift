// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

nonisolated extension SettingsKeys {
	/// What is shown in a conversation, and how incoming text is treated.
	enum Messages {
		private static let group = "Messages -> "

		static let showDateChanges = SettingsKey(group + "Show Date Changes", default: true)
		static let showInlineMedia = SettingsKey(group + "Show Inline Media", default: false)
		static let showJoinLeave = SettingsKey(group + "Show Join Leave", default: true)
		static let autoAddUnreadMarker = SettingsKey(group + "Auto Add Scrollback Mark", default: true)
		static let copyOnSelect = SettingsKey(group + "Copy On Select", default: false)
		static let removeAllFormatting = SettingsKey(group + "Remove All Formatting", default: false)
		static let rightToLeftFormatting = SettingsKey(group + "Right To Left Formatting", default: false)
		static let replyToCTCPRequests = SettingsKey(group + "Reply To CTCP Requests", default: true)

		/// Whether a CTCP `VERSION` reply names the version number as well as
		/// the application. Off, the reply says which client this is and
		/// nothing that narrows down which release, and so which known flaws.
		static let ctcpRevealsClientVersion = SettingsKey(
			group + "CTCP Reveals Client Version",
			default: false
		)

		/// What a CTCP `USERINFO` query is answered with. Empty by default: the
		/// real name is shown to the server already, and any peer may ask.
		static let ctcpUserInfoReply = SettingsKey(
			group + "CTCP User Info Reply",
			default: "",
			validation: { $0.count <= 400 }
		)

		static let detectHighlightSpam = SettingsKey(group + "Detect Highlight Spam", default: true)
		static let filterUnicodeTextSpam = SettingsKey(group + "Filter Unicode Text Spam", default: false)
		static let openBrowserInBackground = SettingsKey(
			group + "Open Browser In Background",
			default: false
		)

		/// Whether the names, pictures and colours people set on the server
		/// (`draft/metadata-2`) are asked for and shown. Off, nothing is
		/// subscribed to.
		static let showServerProfiles = SettingsKey(group + "Show Server Profiles", default: true)

		static let disableNicknameColorHashing = SettingsKey(
			group + "Disable Nickname Color Hashing",
			default: false
		)

		static let nicknameColorStyleOverrides = UntypedSettingsKey(
			group + "Nickname Color Overrides", validation: SettingsValueRepair.nicknameColors
		)

		static let all: [any AnySettingsKey] = [
			showDateChanges, showInlineMedia, showJoinLeave, autoAddUnreadMarker, copyOnSelect,
			removeAllFormatting, rightToLeftFormatting, replyToCTCPRequests, detectHighlightSpam,
			filterUnicodeTextSpam, openBrowserInBackground, disableNicknameColorHashing,
			nicknameColorStyleOverrides, ctcpRevealsClientVersion, ctcpUserInfoReply, showServerProfiles,
		]
	}
}

/** One entry of a highlight list.

 The list is stored as an array of single-field records rather than an array of
 strings, so the field name is spelled out here once instead of being rebuilt
 from `["string": …]` literals at every use. */
nonisolated struct HighlightKeyword: Hashable, Sendable {
	static let field = "string"

	var string: String
}

nonisolated extension HighlightKeyword: SettingValue {
	static func settingValue(from object: Any) -> HighlightKeyword? {
		guard let string = PropertyListValue(propertyList: object)?.dictionary?[field]?.string else {
			return nil
		}

		return HighlightKeyword(string: string)
	}

	var settingObject: Any? {
		[Self.field: string]
	}
}

nonisolated extension SettingsKeys {
	/// Which incoming text counts as a highlight.
	enum Highlights {
		private static let group = "Highlights -> "

		static let matchingMethod = SettingsKey(
			group + "Matching Method",
			default: NicknameHighlightMatchMode.exact
		)

		static let trackLocalNickname = SettingsKey(group + "Track Local Nickname", default: true)

		static let matchKeywords = SettingsKey(
			group + "Match Keywords",
			default: [HighlightKeyword](),
			traits: .unregistered
		)

		static let excludeKeywords = SettingsKey(
			group + "Exclude Keywords",
			default: [HighlightKeyword](),
			traits: .unregistered
		)

		static let all: [any AnySettingsKey] = [
			matchingMethod, trackLocalNickname, matchKeywords, excludeKeywords,
		]
	}
}

nonisolated extension SettingsKeys.Highlights {
	/** The keywords a stored list actually matches on.

	 One implementation, because both the connection layer's snapshot and the
	 maintenance pass that rewrites the stored list have to agree on which
	 entries count: an empty entry matches everything, so it is not a keyword
	 at all, and neither is one that is only spaces, which Settings already
	 shows as blank. Surrounding whitespace is dropped for the same reason: a
	 keyword is what the list shows. */
	static func keywords(in list: [HighlightKeyword]) -> [String] {
		list.map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.isEmpty == false }
	}
}

@MainActor
extension SettingsKeys.Highlights {
	/// Drops the entries that match nothing and sorts what is left, so the
	/// Settings list and the stored value stay in one order.
	static func cleanUpStoredKeywords() {
		clean(matchKeywords)
		clean(excludeKeywords)
	}

	private static func clean(_ key: SettingsKey<[HighlightKeyword]>) {
		key.value = keywords(in: key.value)
			.sorted { $0.caseInsensitiveCompare($1) == .orderedAscending }
			.map(HighlightKeyword.init(string:))
	}
}

/** How a highlight keyword is compared against a message.

 Stored as the integer it declares, so the typed store reads and writes it
 directly. A stored value with no matching case decodes to nothing and the read
 falls back to the key's declared default. The conformance is here because the
 synthesis only happens in the file that declares the enum. */
enum NicknameHighlightMatchMode: UInt, Sendable {
	case partial
	case exact
	case regularExpression
}

extension NicknameHighlightMatchMode: SettingEnum {}

// MARK: - Rules

nonisolated extension SettingsKeys {
	/// The message rules the Rules pane edits and the rule engine runs.
	enum Rules {
		private static let group = "Rules -> "

		/// Every rule, as the property list the editor writes.
		static let messageRules = UntypedSettingsKey(
			group + "Message Rules",
			validation: SettingsValueRepair.messageRules
		)

		static let all: [any AnySettingsKey] = [messageRules]
	}
}

nonisolated extension SettingsKeys {
	/** What the person is told about, and how.

	 Four switches, the way Messages has four: is a conversation muted, does a
	 mention reach me, does it make a sound, and does it count on the Dock. The
	 per-conversation half is `ConversationConfig.pushNotifications`; the rest is
	 here. */
	enum Notifications {
		private static let group = "Notifications -> "

		/// Whether a mention or a private message raises a notification.
		static let notifyAboutMentions = SettingsKey(group + "Notify About Mentions", default: true)

		static let soundIsMuted = SettingsKey(
			group + "Sound Is Muted",
			default: false,
			traits: .unregistered
		)

		static let postWhileInFocus = SettingsKey(group + "Post While In Focus", default: true)
		static let displayDockBadge = SettingsKey(group + "Display Dock Badge", default: true)

		static let publicMessageCountOnDockBadge = SettingsKey(
			group + "Public Message Count On Dock Badge",
			default: false
		)

		/// Whether highlights and unexpected disconnects are also spoken by
		/// VoiceOver, which only matters while it is running.
		static let announceToVoiceOver = SettingsKey(group + "Announce To VoiceOver", default: false)

		static let all: [any AnySettingsKey] = [
			notifyAboutMentions, soundIsMuted, postWhileInFocus, displayDockBadge,
			publicMessageCountOnDockBadge, announceToVoiceOver,
		]
	}
}

nonisolated extension SettingsKeys {
	/// What the transcript's reaction picker offers first.
	enum Reactions {
		private static let group = "Reactions -> "

		/// The emoji the user has reacted with, most recent first. Kept short by
		/// `RecentReactions`; the picker fills the rest of the row from its
		/// common set.
		static let recent = SettingsKey(
			group + "Recently Used",
			default: [String](),
			traits: .unregistered
		)

		static let all: [any AnySettingsKey] = [recent]
	}
}

nonisolated extension SettingsKeys {
	/** The scheme allowlist the transcript's link parser consults.

	 Stored in the application's own domain rather than in the shared container:
	 which schemes this Mac turns into links is a browsing choice, and the
	 connection host has no use for it. */
	enum LinkSchemes {
		private static let group = "Link Schemes -> "
		private static let maximumSchemeLength = 64

		static func isValidScheme(_ scheme: String) -> Bool {
			guard scheme.count <= maximumSchemeLength, let first = scheme.first, first.isLetter else {
				return false
			}
			return scheme.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }
		}

		static let permittedDefault = SettingsKey(
			group + "Permitted Default",
			default: [
				"feed", "ftp", "gopher", "irc", "ircs", "itms", "sftp", "glasstual", "webcal",
			],
			storage: .standard,
			validation: { $0.allSatisfy(isValidScheme) }
		)

		static let permitted = SettingsKey(
			group + "Permitted",
			default: [String](),
			storage: .standard,
			traits: .unregistered,
			validation: { $0.allSatisfy(isValidScheme) }
		)

		/// Makes every scheme a link. A decision this Mac's user makes for
		/// themselves, so no configuration file carries it in or out.
		static let permitAny = SettingsKey(
			group + "Permit Any",
			default: false,
			storage: .standard,
			traits: [.unregistered, .excludedFromExport]
		)

		static let all: [any AnySettingsKey] = [permittedDefault, permitted, permitAny]
	}
}
