// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppIntents

/// What the unread count counts, as the sidebar badges do.
nonisolated enum IntentUnreadKind: String, AppEnum {
	case messages
	case mentions

	static let typeDisplayRepresentation = TypeDisplayRepresentation(
		name: LocalizedStringResource("unread-kind-type", table: "ShortcutIntents")
	)

	static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
		.messages: DisplayRepresentation(title: LocalizedStringResource("unread-kind-messages", table: "ShortcutIntents")),
		.mentions: DisplayRepresentation(title: LocalizedStringResource("unread-kind-mentions", table: "ShortcutIntents")),
	]
}

/// What a conversation can be set to notify about, as its Notifications menu
/// offers it.
nonisolated enum IntentNotificationLevel: String, AppEnum {
	case allMessages
	case mentionsOnly
	case muted

	static let typeDisplayRepresentation = TypeDisplayRepresentation(
		name: LocalizedStringResource("notification-level-type", table: "ShortcutIntents")
	)

	static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
		.allMessages: DisplayRepresentation(title: LocalizedStringResource(
			"notification-level-all-messages",
			table: "ShortcutIntents"
		)),
		.mentionsOnly: DisplayRepresentation(title: LocalizedStringResource(
			"notification-level-mentions-only",
			table: "ShortcutIntents"
		)),
		.muted: DisplayRepresentation(title: LocalizedStringResource("notification-level-muted", table: "ShortcutIntents")),
	]

	/// The level to store: none for a mute, which leaves the level alone.
	var level: NotificationLevel? {
		switch self {
		case .allMessages: .allMessages
		case .mentionsOnly: .mentions
		case .muted: nil
		}
	}
}

/** Marks the user away, or back.

 It asks for no confirmation, so that an automation can run it. The
 description says that other people see the message. */
struct SetAwayStatusIntent: AppIntent {
	static let title = LocalizedStringResource("set-away-title", table: "ShortcutIntents")
	static let description: IntentDescription? = IntentDescription(LocalizedStringResource(
		"set-away-description",
		table: "ShortcutIntents"
	))

	@Parameter(title: LocalizedStringResource("away-parameter", table: "ShortcutIntents"))
	var isAway: Bool

	/// Used when going away only.
	@Parameter(title: LocalizedStringResource("message-parameter", table: "ShortcutIntents"))
	var message: String?

	/// Without one, every connected server.
	@Parameter(title: LocalizedStringResource("server-parameter", table: "ShortcutIntents"))
	var server: ServerEntity?

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		let actions = try IntentCatalog.actions()
		guard isAway else {
			try await actions.setPresent(onServer: server?.id)
			return .result(dialog: IntentDialog(.ShortcutIntents.setPresentDone))
		}
		try await actions.setAway(message, onServer: server?.id)
		return .result(dialog: IntentDialog(.ShortcutIntents.setAwayDone))
	}
}

struct MarkConversationReadIntent: AppIntent {
	static let title = LocalizedStringResource("mark-read-title", table: "ShortcutIntents")
	static let description: IntentDescription? = IntentDescription(LocalizedStringResource(
		"mark-read-description",
		table: "ShortcutIntents"
	))

	/// Without one, every conversation.
	@Parameter(title: LocalizedStringResource("conversation-parameter", table: "ShortcutIntents"))
	var conversation: ConversationEntity?

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		try IntentCatalog.actions().markAsRead(conversation: conversation?.id)
		let dialog: LocalizedStringResource = if let conversation {
			.ShortcutIntents.markReadDone(conversation.name)
		} else {
			.ShortcutIntents.markReadAllDone
		}
		return .result(dialog: IntentDialog(dialog))
	}
}

struct UnreadCountIntent: AppIntent {
	static let title = LocalizedStringResource("unread-count-title", table: "ShortcutIntents")
	static let description: IntentDescription? = IntentDescription(LocalizedStringResource(
		"unread-count-description",
		table: "ShortcutIntents"
	))

	@Parameter(title: LocalizedStringResource("count-parameter", table: "ShortcutIntents"))
	var kind: IntentUnreadKind

	/// Without one, every conversation.
	@Parameter(title: LocalizedStringResource("conversation-parameter", table: "ShortcutIntents"))
	var conversation: ConversationEntity?

	@MainActor
	func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
		let count = try IntentCatalog.actions().unreadCount(kind, in: conversation?.id)
		let dialog: LocalizedStringResource = switch kind {
		case .messages: .ShortcutIntents.unreadMessagesDone(count)
		case .mentions: .ShortcutIntents.unreadMentionsDone(count)
		}
		return .result(value: count, dialog: IntentDialog(dialog))
	}
}

struct SetConversationNotificationsIntent: AppIntent {
	static let title = LocalizedStringResource("notifications-title", table: "ShortcutIntents")
	static let description: IntentDescription? = IntentDescription(LocalizedStringResource(
		"notifications-description",
		table: "ShortcutIntents"
	))

	@Parameter(title: LocalizedStringResource("conversation-parameter", table: "ShortcutIntents"))
	var conversation: ConversationEntity

	@Parameter(title: LocalizedStringResource("level-parameter", table: "ShortcutIntents"))
	var level: IntentNotificationLevel

	/// Used with Muted only. Without them the mute lasts until turned off.
	@Parameter(title: LocalizedStringResource("minutes-parameter", table: "ShortcutIntents"))
	var minutes: Int?

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		let mute = try IntentCatalog.actions().setNotifications(level, minutes: minutes, conversation: conversation.id)
		let name = conversation.name
		let dialog: LocalizedStringResource = switch level {
		case .allMessages: .ShortcutIntents.notificationsAllMessagesDone(name)
		case .mentionsOnly: .ShortcutIntents.notificationsMentionsOnlyDone(name)
		case .muted:
			if case let .until(end) = mute {
				.ShortcutIntents.notificationsMutedUntilDone(name, DateFormatting.upcoming(end))
			} else {
				.ShortcutIntents.notificationsMutedDone(name)
			}
		}
		return .result(dialog: IntentDialog(dialog))
	}
}
