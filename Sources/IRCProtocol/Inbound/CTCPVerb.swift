// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The CTCP extended messages this session names.

 A verb is an ASCII token the sender may spell in any case, so the raw values
 are the upper-cased wire spelling and ``init(wireName:)`` folds to it. A verb
 with no case here is still carried by name, because a query this session does
 not implement is printed and answered by the person, not by the catalogue. */
public nonisolated enum CTCPVerb: String, Sendable, CaseIterable {
	case action = "ACTION"
	case clientInfo = "CLIENTINFO"
	case dcc = "DCC"
	case finger = "FINGER"
	case lagCheck = "LAGCHECK"
	case ping = "PING"
	case time = "TIME"
	case userInfo = "USERINFO"
	case version = "VERSION"

	public init?(wireName: String) {
		self.init(rawValue: wireName.uppercased())
	}

	/// The verb as it goes out inside the frame.
	public var wireName: String {
		rawValue
	}

	/// The verbs a `CLIENTINFO` reply lists: every one this session reads or
	/// answers, which leaves out `LAGCHECK`, a query it sends only to itself.
	static var advertised: [CTCPVerb] {
		allCases.filter { $0 != .lagCheck }
	}

	/// What a peer is told after the verb's name when it asks `CLIENTINFO <verb>`.
	/// This is protocol text that goes to another client, so it stays out of
	/// the String Catalogs, where a translation would change what is sent.
	var clientInfoDescription: String {
		switch self {
		case .action: "shows its text as an action, like /me"
		case .clientInfo: "lists the supported verbs, or describes the one named"
		case .dcc: "offers a file (SEND, or SSEND over TLS) or a direct chat (CHAT, or SCHAT over TLS)"
		case .finger: "returns a short message"
		case .lagCheck: "measures lag to the server"
		case .ping: "returns its token unchanged"
		case .time: "returns the local time in ISO 8601"
		case .userInfo: "returns text the user chose to share"
		case .version: "returns the client name"
		}
	}
}

/** How `CLIENTINFO` is answered.

 With no argument the reply lists the verbs. With one it describes that verb,
 or says through `ERRMSG` that the verb is not one of them. An argument is
 echoed back in the error, so one longer than a `PING` parameter earns no
 reply, the same bound that keeps the session from being an amplifier. */
public nonisolated enum CTCPClientInfo {
	/// The longest argument that is answered, in UTF-8 bytes.
	static let maximumArgumentBytes = 50

	/// The list a bare `CLIENTINFO` is answered with.
	static var verbList: String {
		CTCPVerb.advertised.map(\.wireName).joined(separator: " ")
	}

	public static func reply(toArguments arguments: String) -> CTCPReply? {
		guard arguments.utf8.count <= maximumArgumentBytes else { return nil }

		let verbName = arguments.split(separator: " ", maxSplits: 1).first.map(String.init)

		guard let verbName else {
			return CTCPReply(command: CTCPVerb.clientInfo.wireName, text: verbList)
		}
		guard let verb = CTCPVerb(wireName: verbName), CTCPVerb.advertised.contains(verb) else {
			return CTCPReply(command: "ERRMSG", text: "\(CTCPVerb.clientInfo.wireName) \(verbName) :Unknown CTCP verb")
		}

		return CTCPReply(command: CTCPVerb.clientInfo.wireName, text: "\(verb.wireName) :\(verb.clientInfoDescription)")
	}
}
