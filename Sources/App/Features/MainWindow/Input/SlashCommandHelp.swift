// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Help for aliases with the same behavior. The arguments a command takes are
/// in its ``LocalCommandDescriptor``.
struct SlashCommandHelp {
	let commands: [LocalCommand]
	let description: LocalizedStringResource
	let hint: LocalizedStringResource

	private init(
		_ commands: [LocalCommand],
		_ description: LocalizedStringResource,
		_ hint: LocalizedStringResource = .SlashCommands.hintNoArguments
	) {
		self.commands = commands
		self.description = description
		self.hint = hint
	}

	func suggestion(for command: LocalCommand) -> SlashCommandSuggestion {
		SlashCommandSuggestion(
			name: command.rawValue,
			description: String(localized: description),
			syntax: command.usage,
			argumentHint: String(localized: hint),
			isScript: false
		)
	}

	static let byCommand: [LocalCommand: SlashCommandHelp] = Dictionary(
		uniqueKeysWithValues: entries.flatMap { help in help.commands.map { ($0, help) } }
	)

	private static let entries: [SlashCommandHelp] = [
		.init(
			[.adchat, .chatops, .globops, .locops, .nachat, .wallops],
			.SlashCommands.descriptionOperatorMessage,
			.SlashCommands.hintOperator
		),
		.init([.ame], .SlashCommands.descriptionBroadcastAction, .SlashCommands.hintAllJoinedChannels),
		.init([.amsg], .SlashCommands.descriptionBroadcastMessage, .SlashCommands.hintAllJoinedChannels),
		.init([.aquote, .araw], .SlashCommands.descriptionBroadcastRaw, .SlashCommands.hintIrcProtocolLine),
		.init([.attach], .SlashCommands.descriptionAttach, .SlashCommands.hintZncChannel),
		.init([.autojoin], .SlashCommands.descriptionAutojoin),
		.init([.away], .SlashCommands.descriptionAway, .SlashCommands.hintOptionalReason),
		.init([.back], .SlashCommands.descriptionClearAwayStatus),
		.init([.ban], .SlashCommands.descriptionBan, .SlashCommands.hintChannelPrivileges),
		.init(
			[.banaccount],
			.SlashCommands.descriptionBanAccount,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.cap, .caps], .SlashCommands.descriptionCapabilities),
		.init(
			[.chathistory],
			.SlashCommands.descriptionHistory,
			.SlashCommands.hintChathistorySubcommands
		),
		.init([.clear], .SlashCommands.descriptionClear),
		.init([.clearall], .SlashCommands.descriptionClearAll),
		.init([.close, .remove], .SlashCommands.descriptionClose, .SlashCommands.hintTargetOptional),
		.init([.conn], .SlashCommands.descriptionConnect, .SlashCommands.hintReconnectCurrentEndpoint),
		.init([.ctcp], .SlashCommands.descriptionCtcp, .SlashCommands.hintCtcp),
		.init([.ctcpreply], .SlashCommands.descriptionCtcpReply, .SlashCommands.hintCtcp),
		.init([.cycle, .hop, .rejoin], .SlashCommands.descriptionRejoin),
		.init(
			[.dcc],
			.SlashCommands.descriptionDirectChatFileTransfer,
			.SlashCommands.hintDirectChatFilePath
		),
		.init(
			[.debug, .echo],
			.SlashCommands.descriptionPrintTextToggleLog,
			.SlashCommands.hintLocalTextProtocolLog
		),
		.init(
			[.dehalfop],
			.SlashCommands.descriptionRemoveHalfOperator,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.detach], .SlashCommands.descriptionDetach, .SlashCommands.hintZncChannel),
		.init(
			[.deop],
			.SlashCommands.descriptionRemoveOperator,
			.SlashCommands.hintChannelPrivileges
		),
		.init(
			[.devoice],
			.SlashCommands.descriptionRemoveVoice,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.gline], .SlashCommands.descriptionNetworkBan, .SlashCommands.hintOperator),
		.init(
			[.goto],
			.SlashCommands.descriptionSwitchConversation,
			.SlashCommands.hintSearchConversationName
		),
		.init(
			[.gzline, .zline],
			.SlashCommands.descriptionIpAddressBan,
			.SlashCommands.hintOperator
		),
		.init([.halfop], .SlashCommands.descriptionHalfop, .SlashCommands.hintChannelPrivileges),
		.init([.ignore], .SlashCommands.descriptionIgnore, .SlashCommands.hintNicknameAddressBook),
		.init([.invite], .SlashCommands.descriptionInvite, .SlashCommands.hintNicknamesChannelLast),
		.init([.ison], .SlashCommands.descriptionCheckOnlineNicknames, .SlashCommands.hintNicknames),
		.init(
			[.j, .join],
			.SlashCommands.descriptionJoin,
			.SlashCommands.hintChannelsCommaSeparatedKeys
		),
		.init([.joinRandom], .SlashCommands.descriptionRandomJoin, .SlashCommands.hintCount),
		.init(
			[.kb, .kickban],
			.SlashCommands.descriptionBanRemoveUser,
			.SlashCommands.hintChannelPrivileges
		),
		.init(
			[.kick],
			.SlashCommands.descriptionRemoveChannelUser,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.kill], .SlashCommands.descriptionDisconnectUser, .SlashCommands.hintOperator),
		.init([.lagcheck], .SlashCommands.descriptionMeasureRoundTrip),
		.init([.leave, .part], .SlashCommands.descriptionLeaveChannel, .SlashCommands.hintChannel),
		.init([.list], .SlashCommands.descriptionBrowseChannels),
		.init([.modeShortcut, .mode], .SlashCommands.descriptionMode, .SlashCommands.hintMode),
		.init([.me, .ume], .SlashCommands.descriptionAction, .SlashCommands.hintMessage),
		.init([.metadata], .SlashCommands.descriptionMetadata, .SlashCommands.hintMetadata),
		.init(
			[.monitor, .watch],
			.SlashCommands.descriptionOnlineStatusList,
			.SlashCommands.hintListStatusClear
		),
		.init([.msg, .umsg], .SlashCommands.descriptionMessage, .SlashCommands.hintTargets),
		.init([.mute], .SlashCommands.descriptionMute),
		.init([.mylag], .SlashCommands.descriptionReportConnectionLatency),
		.init([.myversion], .SlashCommands.descriptionVersion),
		.init([.names], .SlashCommands.descriptionNames, .SlashCommands.hintChannels),
		.init([.nick], .SlashCommands.descriptionNick, .SlashCommands.hintNickname),
		.init([.notice, .unotice], .SlashCommands.descriptionNotice, .SlashCommands.hintTargets),
		.init(
			[.notifybubble],
			.SlashCommands.descriptionNotification,
			.SlashCommands.hintNotification
		),
		.init([.notifysound], .SlashCommands.descriptionSound, .SlashCommands.hintSound),
		.init([.omsg], .SlashCommands.descriptionChannelOperatorMessage, .SlashCommands.hintChannel),
		.init(
			[.onotice],
			.SlashCommands.descriptionChannelOperatorNotice,
			.SlashCommands.hintChannel
		),
		.init([.op], .SlashCommands.descriptionGrantOperator, .SlashCommands.hintChannelPrivileges),
		.init([.pass], .SlashCommands.descriptionPassword, .SlashCommands.hintPlaceholderValues),
		.init(
			[.query],
			.SlashCommands.descriptionOpenPrivateConversation,
			.SlashCommands.hintNicknameFirstMessage
		),
		.init(
			[.quiet],
			.SlashCommands.descriptionPreventSpeaking,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.quit], .SlashCommands.descriptionDisconnectNetwork, .SlashCommands.hintOptionalReason),
		.init([.quote, .raw], .SlashCommands.descriptionRaw, .SlashCommands.hintIrcProtocolLine),
		.init([.recv], .SlashCommands.descriptionReceive, .SlashCommands.hintIrcProtocolLine),
		.init([.sasl], .SlashCommands.descriptionSasl, .SlashCommands.hintSaslStatusMechanism),
		.init([.server], .SlashCommands.descriptionServer, .SlashCommands.hintPortTlsPrefix),
		.init(
			[.transport],
			.SlashCommands.descriptionTransport,
			.SlashCommands.hintTransport
		),
		.init([.redact], .SlashCommands.descriptionRedact, .SlashCommands.hintRedact),
		.init([.register], .SlashCommands.descriptionRegister, .SlashCommands.hintRegister),
		.init(
			[.serverconfig],
			.SlashCommands.descriptionServerconfig,
			.SlashCommands.hintServerconfig
		),
		.init(
			[.channelconfig],
			.SlashCommands.descriptionChannelconfig,
			.SlashCommands.hintChannelconfig
		),
		.init([.answer], .SlashCommands.descriptionAnswer, .SlashCommands.hintAnswer),
		.init([.yes], .SlashCommands.descriptionYes, .SlashCommands.hintYes),
		.init([.no], .SlashCommands.descriptionNo, .SlashCommands.hintNo),
		.init([.prompts], .SlashCommands.descriptionPrompts),
		.init([.setcolor], .SlashCommands.descriptionColor, .SlashCommands.hintNickname),
		.init([.setname], .SlashCommands.descriptionRealName, .SlashCommands.hintRealName),
		.init([.setqueryname], .SlashCommands.descriptionQueryName, .SlashCommands.hintNickname),
		.init(
			[.shun],
			.SlashCommands.descriptionServerUserRestriction,
			.SlashCommands.hintOperator
		),
		.init([.accept], .SlashCommands.descriptionAccept, .SlashCommands.hintNickname),
		.init([.silence], .SlashCommands.descriptionSilence, .SlashCommands.hintAddRemoveMask),
		.init([.sme], .SlashCommands.descriptionSecretAction, .SlashCommands.hintTargets),
		.init([.smsg], .SlashCommands.descriptionSecretMessage, .SlashCommands.hintTargets),
		.init([.sslcontext], .SlashCommands.descriptionCertificate),
		.init([.topicShortcut, .topic], .SlashCommands.descriptionTopic, .SlashCommands.hintTopic),
		.init([.tage], .SlashCommands.descriptionReportProjectTime),
		.init([.tempshun], .SlashCommands.descriptionTemporaryShun, .SlashCommands.hintOperator),
		.init(
			[.timer],
			.SlashCommands.descriptionTimer,
			.SlashCommands.hintSecondsRepeatManagement
		),
		.init([.umode], .SlashCommands.descriptionUserMode, .SlashCommands.hintPlaceholderValues),
		.init([.unban], .SlashCommands.descriptionRemoveBan, .SlashCommands.hintChannelPrivileges),
		.init(
			[.unignore],
			.SlashCommands.descriptionRemoveIgnoreRule,
			.SlashCommands.hintNicknameAddressBook
		),
		.init([.unmute], .SlashCommands.descriptionRestoreNotificationSounds),
		.init(
			[.unquiet],
			.SlashCommands.descriptionRestoreSpeaking,
			.SlashCommands.hintChannelPrivileges
		),
		.init([.verify], .SlashCommands.descriptionVerify, .SlashCommands.hintVerify),
		.init([.voice], .SlashCommands.descriptionVoice, .SlashCommands.hintChannelPrivileges),
		.init([.weights], .SlashCommands.descriptionNicknameCompletionPriorities),
		.init(
			[.whisper],
			.SlashCommands.descriptionWhisper,
			.SlashCommands.hintWhisperChannel
		),
		.init(
			[.who],
			.SlashCommands.descriptionMatchingUserInformation,
			.SlashCommands.hintPlaceholderValues
		),
		.init(
			[.whois],
			.SlashCommands.descriptionUserInformation,
			.SlashCommands.hintNicknamePrivateConversation
		),
		.init([.whowas], .SlashCommands.descriptionPreviousNickname, .SlashCommands.hintNickname),
		.init([.xdcc], .SlashCommands.descriptionXdcc, .SlashCommands.hintXdccPacks),
		.init([.znccert], .SlashCommands.descriptionZncCertificate),
	]
}
