// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What the app knows about one command: who handles it, what it takes, and
/// whether a line of it may be remembered.
struct LocalCommandDescriptor {
	let group: LocalCommand.Group
	/// The arguments as help shows them, or `nil` for a command without any.
	let syntax: LocalizedStringResource?
	/// The fewest arguments the syntax asks for. Written out, because the
	/// syntax is translated text.
	let minimumArguments: Int
	let secret: SecretRule
	let isDeveloperModeOnly: Bool

	init(
		_ group: LocalCommand.Group,
		_ syntax: LocalizedStringResource? = nil,
		minimum: Int = 0,
		secret: SecretRule = .never,
		developerOnly: Bool = false
	) {
		self.group = group
		self.syntax = syntax
		minimumArguments = minimum
		self.secret = secret
		isDeveloperModeOnly = developerOnly
	}
}

extension LocalCommand {
	/** The handler a command belongs to.

	 One case per handler and nothing above them: `ServerSession.sendCommand` reads
	 this and calls the handler, so a name here is the name of a function rather
	 than a level in a taxonomy. */
	enum Group: Sendable, Equatable {
		case directChat
		case message
		case broadcast
		case ctcp
		case configuration
		case timer
		case moderation
		case lifecycle
		case window
		case mode
		case conversation
		case znc
		case raw
		case request
		case operatorControl
		/// One line of text to the network's operators: `/globops`, `/wallops`.
		case operatorMessage
		case session
		case notification
		case capability
		case information
		case xdcc
		/// Accounts and profiles on the server: `/register`, `/verify`, `/metadata`.
		case account
		/// Answering and listing questions: `/answer`, `/yes`, `/no`, `/prompts`.
		/// Only the message field answers them; the session refuses them.
		case prompt
		/// No handler of the session's own: a user script of that name runs, or
		/// the line goes to the server as typed.
		case forwarded
	}

	/// Without a `default`, so a command cannot be added undescribed.
	var descriptor: LocalCommandDescriptor {
		switch self {
		case .accept: .init(.capability, .CommandSyntax.syntaxNickname, minimum: 1)
		case .adchat, .chatops, .globops, .locops, .nachat, .wallops:
			.init(.operatorMessage, .CommandSyntax.syntaxMessage, minimum: 1)
		case .ame, .amsg: .init(.broadcast, .CommandSyntax.syntaxMessage, minimum: 1)
		case .answer: .init(.prompt, .CommandSyntax.syntaxAnswer, minimum: 1)
		case .aquote, .araw, .quote, .raw: .init(.raw, .CommandSyntax.syntaxIrcLine, minimum: 1, secret: .wireLine)
		case .attach, .detach: .init(.znc, .CommandSyntax.syntaxChannelOptional)
		case .autojoin, .back, .sslcontext: .init(.session)
		case .away, .quit: .init(.session, .CommandSyntax.syntaxComment)
		case .ban, .quiet, .unban, .unquiet: .init(.moderation, .CommandSyntax.syntaxChannelNicknameMask, minimum: 1)
		case .banaccount: .init(.moderation, .CommandSyntax.syntaxChannelNickname, minimum: 1)
		case .cap, .caps: .init(.raw)
		case .channelconfig:
			.init(
				.configuration,
				.CommandSyntax.syntaxChannelconfig,
				secret: .setting(ConfigurationSecrets.channelFields, position: 0 ... 1)
			)
		case .chathistory: .init(.capability, .CommandSyntax.syntaxSubcommandTargetArguments, minimum: 1)
		case .clear, .clearall, .list: .init(.window)
		case .close, .remove: .init(.window, .CommandSyntax.syntaxTargetOptional)
		case .conn: .init(.session, .CommandSyntax.syntaxServerOptional)
		case .ctcp, .ctcpreply: .init(.ctcp, .CommandSyntax.syntaxNicknameCommandArguments, minimum: 2)
		case .cycle, .hop, .rejoin: .init(.lifecycle)
		case .dcc: .init(.directChat, .CommandSyntax.syntaxDccChatSendAnswerCertificates, minimum: 1)
		case .debug, .echo: .init(.raw, .CommandSyntax.syntaxRawMessage, minimum: 1)
		case .gline, .gzline, .shun, .zline:
			.init(.operatorControl, .CommandSyntax.syntaxMaskDurationReason, minimum: 1)
		case .goto: .init(.window, .CommandSyntax.syntaxNameFragment, minimum: 1)
		case .ignore: .init(.configuration, .CommandSyntax.syntaxIgnoreListFlags)
		case .invite: .init(.lifecycle, .CommandSyntax.syntaxNicknamesChannel, minimum: 1)
		case .ison: .init(.request, .CommandSyntax.syntaxNicknames, minimum: 1)
		case .j, .join: .init(.lifecycle, .CommandSyntax.syntaxChannelsKeys)
		case .joinRandom: .init(.lifecycle, .CommandSyntax.syntaxCount, developerOnly: true)
		case .kb, .kick, .kickban: .init(.moderation, .CommandSyntax.syntaxChannelNicknameReason, minimum: 1)
		case .kill: .init(.operatorControl, .CommandSyntax.syntaxNicknameReason, minimum: 1)
		case .lagcheck, .mylag, .myversion, .weights: .init(.information)
		case .leave, .part: .init(.lifecycle, .CommandSyntax.syntaxChannelReason)
		case .me, .ume: .init(.message, .CommandSyntax.syntaxMessage, minimum: 1)
		case .metadata: .init(.account, .CommandSyntax.syntaxMetadata, minimum: 1)
		case .mode, .modeShortcut: .init(.mode, .CommandSyntax.syntaxTargetFlagsArguments)
		case .monitor, .watch: .init(.capability, .CommandSyntax.syntaxListStatusClear, minimum: 1)
		case .msg, .notice, .sme, .smsg, .umsg, .unotice:
			.init(.message, .CommandSyntax.syntaxMessageTargets, minimum: 2, secret: .serviceMessage)
		case .mute, .unmute: .init(.notification)
		case .names: .init(.request, .CommandSyntax.syntaxChannels, minimum: 1)
		case .nick: .init(.session, .CommandSyntax.syntaxNickname, minimum: 1)
		case .no: .init(.prompt, .CommandSyntax.syntaxNo)
		case .notifybubble: .init(.notification, .CommandSyntax.syntaxChannelMessage, minimum: 1)
		case .notifysound: .init(.notification, .CommandSyntax.syntaxSound, minimum: 1)
		case .omsg, .onotice:
			.init(.message, .CommandSyntax.syntaxOperatorMessage, minimum: 1, secret: .serviceMessage)
		case .op, .deop, .halfop, .dehalfop, .voice, .devoice:
			.init(.mode, .CommandSyntax.syntaxChannelNicknames, minimum: 1)
		case .pass: .init(.forwarded, .CommandSyntax.syntaxPassword, minimum: 1, secret: .always)
		case .prompts: .init(.prompt)
		case .query: .init(.conversation, .CommandSyntax.syntaxNicknameMessage, minimum: 1, secret: .serviceMessage)
		case .recv:
			.init(.request, .CommandSyntax.syntaxIrcLine, minimum: 1, secret: .wireLine, developerOnly: true)
		case .redact: .init(.request, .CommandSyntax.syntaxMessageIdentifierReason)
		case .register: .init(.account, .CommandSyntax.syntaxRegister, secret: .always)
		case .sasl: .init(.session, .CommandSyntax.syntaxSaslStatusMechanism, secret: .subcommand(["token"]))
		case .server:
			.init(.session, .CommandSyntax.syntaxAddressPortPassword, minimum: 1, secret: .serverPassword)
		case .serverconfig:
			.init(
				.configuration,
				.CommandSyntax.syntaxServerconfig,
				secret: .setting(ConfigurationSecrets.serverFields, position: 0 ... 0)
			)
		case .setcolor: .init(.window, .CommandSyntax.syntaxNicknameColor, minimum: 1)
		case .setname: .init(.request, .CommandSyntax.syntaxRealName, minimum: 1)
		case .setqueryname: .init(.conversation, .CommandSyntax.syntaxNickname, minimum: 1)
		case .silence: .init(.capability, .CommandSyntax.syntaxMaskNickname)
		case .tage: .init(.information, developerOnly: true)
		case .tempshun: .init(.operatorControl, .CommandSyntax.syntaxMaskNicknameReason, minimum: 1)
		case .timer: .init(.timer, .CommandSyntax.syntaxSecondsRepeatCommand, minimum: 1, secret: .nestedCommand)
		case .topic, .topicShortcut: .init(.conversation, .CommandSyntax.syntaxTopic)
		case .transport: .init(.configuration, .CommandSyntax.syntaxTransport)
		case .umode: .init(.capability, .CommandSyntax.syntaxFlagsArguments)
		case .unignore: .init(.configuration, .CommandSyntax.syntaxUnignoreNicknameMaskNumber)
		case .verify: .init(.account, .CommandSyntax.syntaxVerify, minimum: 1, secret: .always)
		case .whisper:
			.init(.conversation, .CommandSyntax.syntaxWhisperNicknameMessage, minimum: 2, secret: .serviceMessage)
		case .who: .init(.information, .CommandSyntax.syntaxChannelMaskFlags, minimum: 1)
		case .whois: .init(.information, .CommandSyntax.syntaxNicknameOptional)
		case .whowas: .init(.forwarded, .CommandSyntax.syntaxNickname, minimum: 1)
		case .xdcc: .init(.xdcc, .CommandSyntax.syntaxXdccSendBatchList, minimum: 1)
		case .yes: .init(.prompt, .CommandSyntax.syntaxYes)
		case .znccert: .init(.znc)
		}
	}
}
