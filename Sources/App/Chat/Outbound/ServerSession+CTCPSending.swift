// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	/// The `String` spelling is for the verb a person typed after `/ctcp`, which
	/// this session is free to know nothing about. Everything it sends on its own
	/// goes out through the ``CTCPVerb`` overload.
	func sendCTCPQuery(_ nickname: String, command: String, text: String?) {
		send(
			.privmsg,
			arguments: [nickname, CTCPPayload.framed(command: command, text: text, sanitizingLineBreaks: false)]
		)
	}

	func sendCTCPQuery(_ nickname: String, command: CTCPVerb, text: String?) {
		sendCTCPQuery(nickname, command: command.wireName, text: text)
	}

	func sendCTCPReply(_ nickname: String, command: String, text: String?) {
		send(
			.notice,
			arguments: [nickname, CTCPPayload.framed(command: command, text: text, sanitizingLineBreaks: true)]
		)
	}

	func sendCTCPPing(_ nickname: String) {
		sendCTCPQuery(nickname, command: .ping, text: String(Date().timeIntervalSince1970))
	}
}
