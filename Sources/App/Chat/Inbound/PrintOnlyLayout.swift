// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import IRCProtocol

/// Where a QUIT or NICK message keeps its payload. A print-only message leads
/// with the name of the conversation it prints into; a live one does not.
struct PrintOnlyLayout {
	let conversationName: String?
	let payload: String?

	init(_ message: Message) {
		let offset = message.isPrintOnlyMessage ? 1 : 0
		conversationName = message.isPrintOnlyMessage ? message.params.first : nil
		payload = message.params.count > offset ? message.params[offset] : nil
	}
}
