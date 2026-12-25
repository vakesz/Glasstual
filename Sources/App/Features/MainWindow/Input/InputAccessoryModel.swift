// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Observation

/// What the strip above the message field shows.
@MainActor
@Observable
final class InputAccessoryModel {
	/// What the draft answers. ``InputField/reply`` is the one place that sets
	/// it, because the field's placeholder names the recipient too.
	var reply: InputReply?
	private(set) var typingNicknames: [String] = []

	var hasContent: Bool {
		reply != nil || typingNicknames.isEmpty == false
	}

	func setTypingNicknames(_ nicknames: [String]) {
		typingNicknames = nicknames
	}
}
