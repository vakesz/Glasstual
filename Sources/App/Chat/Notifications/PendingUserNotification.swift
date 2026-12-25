// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Who would read a reply typed into a message notification.
nonisolated enum NotificationReplyAudience: Sendable {
	case channel
	case person
	/// No reply is offered: there is no conversation, or what arrived was not
	/// for everybody who would read the answer.
	case nobody
}

/** One notification, as the connection describes it.

 The title is who or what it is about, the subtitle is where it happened and
 the body is the detail: the shape Messages and Mail use, and the shape every
 event takes. */
struct PendingUserNotification {
	var event: UserNotificationEvent
	var title: String
	var subtitle: String?
	var body: String?
	var payload: UserNotificationPayload
	var replyAudience = NotificationReplyAudience.nobody

	/** Whether this one interrupts.

	 The first notification of a burst in a conversation alerts; the ones behind
	 it are added to Notification Center quietly. */
	var alerts = true

	/// Whether the notification carries a sound for the system to play.
	var playsSound = true
}
