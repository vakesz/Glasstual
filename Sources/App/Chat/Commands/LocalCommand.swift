// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A command the user types into the input field.
///
/// The raw value is the name as typed, lower-cased: it is the only key the
/// session matches a `/command` against. Cases whose Swift name cannot be the
/// wire name — a shorthand, or a name with an underscore — spell theirs out.
enum LocalCommand: String, Sendable, CaseIterable {
	case accept
	case adchat
	case ame
	case amsg
	case answer
	case aquote
	case araw
	case attach
	case autojoin
	case away
	case back
	case ban
	case banaccount
	case cap
	case caps
	case chathistory
	case chatops
	case channelconfig
	case clear
	case clearall
	case close
	case conn
	case ctcp
	case ctcpreply
	case cycle
	case dcc
	case debug
	case dehalfop
	case detach
	case deop
	case devoice
	case echo
	case gline
	case globops
	case goto
	case gzline
	case halfop
	case hop
	case ignore
	case invite
	case ison
	case j
	case join
	case joinRandom = "join_random"
	case kb
	case kick
	case kickban
	case kill
	case lagcheck
	case leave
	case list
	case locops
	/// `/m`, the shorthand for `/mode`.
	case modeShortcut = "m"
	case me
	case metadata
	case mode
	case monitor
	case msg
	case mute
	case mylag
	case myversion
	case nachat
	case names
	case nick
	case no
	case notice
	case notifybubble
	case notifysound
	case omsg
	case onotice
	case op
	case part
	case pass
	case prompts
	case query
	case quiet
	case quit
	case quote
	case raw
	case recv
	case redact
	case register
	case rejoin
	case remove
	case sasl
	case server
	case serverconfig
	case setcolor
	case setname
	case setqueryname
	case shun
	case silence
	case sme
	case smsg
	case sslcontext
	/// `/t`, the shorthand for `/topic`.
	case topicShortcut = "t"
	case tage
	case tempshun
	case timer
	case topic
	case transport
	case ume
	case umode
	case umsg
	case unban
	case unignore
	case unmute
	case unotice
	case unquiet
	case verify
	case voice
	case wallops
	case watch
	case weights
	case whisper
	case who
	case whois
	case whowas
	case xdcc
	case yes
	case zline
	case znccert
}

extension LocalCommand {
	/// Matches the name however the user capitalised it.
	init?(typedName: String) {
		self.init(rawValue: typedName.lowercased())
	}

	/// The name as the transcript spells it back to the user.
	var displayName: String {
		rawValue.uppercased()
	}

	/** The wire command this `/command` relays to unchanged, or `nil` when it has
	 no wire name of its own.

	 The two catalogues key on the same lower-cased spelling, so a command the
	 session passes straight through — `/gline`, `/monitor`, `/silence` — is the
	 remote command of the same name. A handler that builds its own line names
	 the `RemoteCommand` it sends instead. */
	var relayedRemoteCommand: RemoteCommand? {
		RemoteCommand(rawValue: rawValue)
	}

	/// The handler the command belongs to.
	var group: Group {
		descriptor.group
	}

	/// Kept out of completion, and refused with a message rather than forwarded
	/// to the server, unless the developer-mode setting is on.
	var isDeveloperModeOnly: Bool {
		descriptor.isDeveloperModeOnly
	}

	/// The command and its arguments as help and an invalid-syntax message
	/// show them: `/kick [channel] <nickname> [reason]`.
	var usage: String {
		guard let syntax = descriptor.syntax else { return "/" + rawValue }

		return String(localized: .SlashCommands.syntaxWithArguments(rawValue, String(localized: syntax)))
	}
}
