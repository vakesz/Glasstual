// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The destination is fixed when execution starts. A reused conversation name
/// or a reconnected server is a different destination for delayed script output.
@MainActor
final class ScriptInvocation {
	let sessionIdentifier: UUID
	let connectionIdentifier: String?
	let targetName: String?
	weak var conversation: Conversation?

	init(session: ServerSession, target: String?) {
		sessionIdentifier = session.startup.identifier
		connectionIdentifier = session.socket?.uniqueIdentifier
		targetName = target
		conversation = target.flatMap(session.findConversation)
	}
}
