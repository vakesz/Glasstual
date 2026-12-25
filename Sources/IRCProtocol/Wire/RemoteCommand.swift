// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A command that travels on the wire.
///
/// The raw value is the wire name, lower-cased, which is what an inbound line
/// is matched against.
public nonisolated enum RemoteCommand: String, Sendable, CaseIterable {
	/// Caller ID: `ACCEPT <nick>[,<nick>...]`, `ACCEPT -<nick>` and `ACCEPT *`.
	case accept
	case account
	/// IRCv3 `labeled-response`: the answer a server sends when it has nothing
	/// else to say about a labelled command. Inbound only, like `PASS` it has
	/// no trailing-parameter rule because the session never sends one.
	case ack
	case adchat
	case authenticate
	case away
	case batch
	/// soju's `soju.im/bouncer-networks`: `BOUNCER <subcommand> [<netid>] [<attributes>]`.
	case bouncer
	case cap
	case certinfo
	case chathistory
	case chatops
	case chghost
	case error
	case fail
	case gline
	case globops
	case gzline
	case invite
	/// `draft/extended-isupport`: asks for the full RPL_ISUPPORT list.
	case isupport
	case ison
	case join
	case kick
	case kill
	case list
	case markread
	case locops
	/// IRCv3 `draft/metadata-2`: `METADATA <target> <subcommand> [<params>]`,
	/// and the server's `METADATA <target> <key> <visibility> :<value>`.
	case metadata
	case mode
	case monitor
	case nachat
	case names
	case nick
	case note
	case notice
	case part
	case pass
	case ping
	case pong
	case privmsg
	/// A `PRIVMSG` whose body is a CTCP `ACTION`. Outbound only: a received
	/// action is recognised from the payload, not from the command word, so the
	/// raw value is deliberately not a legal command name — a wire command
	/// cannot contain a space, which is what keeps an inbound line from ever
	/// selecting this case.
	case privmsgAction = "privmsg action"
	case quit
	case redact
	/// IRCv3 `draft/account-registration`: `REGISTER <account> <email> <password>`.
	case register
	/// IRCv3 `draft/channel-rename`: `RENAME <old> <new> [:reason]`.
	case rename
	case setname
	case shun
	case silence
	case tagmsg
	case tempshun
	case topic
	case user
	/// IRCv3 `draft/account-registration`: `VERIFY <account> <code>`.
	case verify
	case wallops
	case warn
	case watch
	case who
	case whois
	case whowas
	case zline
}

/// Where a command's trailing parameter begins.
///
/// Every parameter before it is one wire token; the one at that index carries
/// the rest of the line behind a colon.
nonisolated enum TrailingParameter: Sendable, Equatable {
	case startsAtArgument(Int)

	/// The command never takes a trailing parameter, so each of its parameters
	/// is its own wire token.
	case never
}

public nonisolated extension RemoteCommand { // nonisolated: pure
	/// Matches the wire name however the server capitalised it.
	init?(wireName: String) {
		self.init(rawValue: wireName.lowercased())
	}

	/// Whether the command tells of something that happened in a conversation,
	/// as opposed to something said there. History can repeat it.
	var isConversationEvent: Bool {
		switch self {
		case .join, .part, .kick, .quit, .nick, .mode, .topic: true
		default: false
		}
	}

	/// The wire name as it goes out.
	var wireName: String {
		self == .privmsgAction ? "PRIVMSG" : rawValue.uppercased()
	}
}

nonisolated extension RemoteCommand { // nonisolated: pure
	/// Where the command puts its trailing parameter, or `nil` when it has no
	/// fixed position and a caller has to mark its own.
	var trailingParameter: TrailingParameter? {
		Self.trailingParameters[self]
	}

	/** `PASS` is deliberately absent: a password is one token wherever it sits,
	 and colonising it by position would change the credential. */
	private static let trailingParameters: [RemoteCommand: TrailingParameter] = [
		.accept: .never,
		.account: .never,
		.adchat: .startsAtArgument(0),
		.authenticate: .never,
		.away: .startsAtArgument(0),
		.batch: .never,
		/* Every parameter of a BOUNCER subcommand is one token: attribute lists
			escape their spaces like message tags do. */
		.bouncer: .never,
		.cap: .never,
		.certinfo: .never,
		/* Every parameter of a CHATHISTORY subcommand is one token: the subcommand,
			a target, a selector such as `timestamp=…` and a limit. */
		.chathistory: .never,
		.chatops: .startsAtArgument(0),
		.chghost: .never,
		.error: .startsAtArgument(0),
		.fail: .startsAtArgument(2),
		.gline: .startsAtArgument(2),
		.globops: .startsAtArgument(0),
		.gzline: .startsAtArgument(2),
		.invite: .never,
		.isupport: .never,
		.ison: .never,
		.join: .never,
		.kick: .startsAtArgument(2),
		.kill: .startsAtArgument(1),
		.list: .never,
		.markread: .never,
		.locops: .startsAtArgument(0),
		/* A value with a space, an empty value or one starting with `:` travels
			as the trailing parameter on its own; `METADATA * SET key` without a
			value is a removal and must not grow an empty trailing one. */
		.metadata: .never,
		.mode: .never,
		.monitor: .never,
		.nachat: .startsAtArgument(0),
		.names: .never,
		.nick: .never,
		.note: .startsAtArgument(2),
		.notice: .startsAtArgument(1),
		.part: .startsAtArgument(1),
		.ping: .never,
		.pong: .never,
		.privmsg: .startsAtArgument(1),
		.privmsgAction: .startsAtArgument(1),
		.quit: .startsAtArgument(0),
		/* `REDACT <target> <msgid> [:reason]`: the reason is the only free text. */
		.redact: .startsAtArgument(2),
		/* A password with a space travels as the trailing parameter on its own. */
		.register: .never,
		/* `RENAME <old> <new> [:reason]`: the reason is the only free text. */
		.rename: .startsAtArgument(2),
		.setname: .startsAtArgument(0),
		.shun: .startsAtArgument(2),
		.silence: .never,
		.tagmsg: .never,
		.tempshun: .startsAtArgument(1),
		.topic: .startsAtArgument(1),
		.user: .startsAtArgument(3),
		.verify: .never,
		.wallops: .startsAtArgument(0),
		.warn: .startsAtArgument(2),
		.watch: .never,
		.who: .never,
		.whois: .never,
		.whowas: .never,
		.zline: .startsAtArgument(2),
	]
}
