// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What a menu command needs from the selection before it may be chosen. A
/// ``MenuCommandRule`` holds a set of these, so reading the rule says what the
/// command needs without tracing a branch.
nonisolated struct MenuCommandRequirement: OptionSet, Sendable {
	let rawValue: Int

	/// A server is selected.
	static let session = Self(rawValue: 1 << 0)
	/// The selected server has finished registering.
	static let loggedIn = Self(rawValue: 1 << 1)
	/// The selected server reports its user as an IRC operator.
	static let ircOperator = Self(rawValue: 1 << 2)
	/// A conversation is selected.
	static let conversation = Self(rawValue: 1 << 3)
	/// A conversation is selected and it is not the server console.
	static let notConsole = Self(rawValue: 1 << 4)
	/// The selected conversation is a channel.
	static let channel = Self(rawValue: 1 << 5)
	/// The selected conversation is a channel or a direct conversation.
	static let channelOrDirect = Self(rawValue: 1 << 6)
	/// The selected conversation is active.
	static let activeConversation = Self(rawValue: 1 << 7)
	/// The user is in the selected channel.
	static let joined = Self(rawValue: 1 << 8)
	/// The selected channel is one the user may join now.
	static let joinable = Self(rawValue: 1 << 9)
	/// The user's rank in the channel allows changing modes.
	static let canChangeModes = Self(rawValue: 1 << 10)
	/// The user's rank and the channel's topic mode allow changing the topic.
	static let canModifyTopic = Self(rawValue: 1 << 11)
	/// Another channel exists on the server to invite to.
	static let otherChannelExists = Self(rawValue: 1 << 12)
	/// Transcripts are being written to disk.
	static let writingTranscripts = Self(rawValue: 1 << 13)
	/// The server supports the ban exception list.
	static let banExceptionList = Self(rawValue: 1 << 14)
	/// The server supports the invite exception list.
	static let inviteExceptionList = Self(rawValue: 1 << 15)
	/// The server supports the quiet list.
	static let quietList = Self(rawValue: 1 << 16)
	/// The selected conversation is a direct conversation.
	static let direct = Self(rawValue: 1 << 17)
	/// A conversation is selected and it is not a channel.
	static let notChannel = Self(rawValue: 1 << 18)
	/// The selection shows a transcript.
	static let transcript = Self(rawValue: 1 << 19)
	/// The transcript holds highlighted lines to step through.
	static let highlightedLines = Self(rawValue: 1 << 20)
	/// Text is selected in the transcript.
	static let selection = Self(rawValue: 1 << 21)
	/// Highlights are being collected.
	static let loggingHighlights = Self(rawValue: 1 << 22)
	/// The selected server may be copied. A bouncer lists its networks itself,
	/// so a copy of one would be a second connection to the same network.
	static let duplicable = Self(rawValue: 1 << 23)
	/// The server carries message tags, which replies and reactions travel in.
	static let messageTags = Self(rawValue: 1 << 24)
	/// The server can say which channel a private message belongs to.
	static let channelContext = Self(rawValue: 1 << 25)
	/// The server takes uploaded files.
	static let fileHost = Self(rawValue: 1 << 26)

	/// Acting on people in the active conversation.
	static let activeMembers: Self = [.loggedIn, .notConsole, .activeConversation]
	/// Acting on a member of the active channel.
	static let channelManagement: Self = [.loggedIn, .channel, .activeConversation]
}

/// The selection a command is judged against. It holds what is selected and
/// answers each requirement on demand, so the permission and list lookups run
/// only for commands that ask for them.
@MainActor
struct MenuCommandContext {
	let session: ServerSession?
	let conversation: Conversation?
	let transcript: TranscriptController?

	func satisfies(_ requirements: MenuCommandRequirement) -> Bool {
		let checks: [(MenuCommandRequirement, () -> Bool)] = [
			(.session, { session != nil }),
			(.loggedIn, { session?.isLoggedIn == true }),
			(.ircOperator, { session?.identity.isIRCop == true }),
			(.conversation, { conversation != nil }),
			(.notConsole, { conversation?.isConsole == false }),
			(.channel, { conversation?.isChannel == true }),
			(.channelOrDirect, { conversation.map { $0.isChannel || $0.isDirect } == true }),
			(.activeConversation, { conversation?.isActive == true }),
			(.joined, { permissions.isJoined }),
			(.joinable, { conversation.map { session?.canJoin($0) == true } == true }),
			(.canChangeModes, { permissions.canChangeModes }),
			(.canModifyTopic, { permissions.canModifyTopic }),
			(.otherChannelExists, { hasOtherChannel }),
			(.writingTranscripts, { TranscriptFolderAccess.isWritingTranscripts }),
			(.banExceptionList, { session?.supportInfo.isListSupported(.banException) == true }),
			(.inviteExceptionList, { session?.supportInfo.isListSupported(.inviteException) == true }),
			(.quietList, { session?.supportInfo.isListSupported(.quiet) == true }),
			(.direct, { conversation?.isDirect == true }),
			(.notChannel, { conversation?.isChannel == false }),
			(.transcript, { transcript != nil }),
			(.highlightedLines, { transcript?.hasHighlightedLines == true }),
			(.selection, { transcript?.backingView?.hasSelection == true }),
			(.loggingHighlights, { SettingsKeys.Logging.logHighlights.value }),
			(.duplicable, { session?.isBouncerNetwork == false }),
			(.messageTags, { session?.isCapabilityEnabled(.messageTags) == true }),
			(.channelContext, { session?.canSendChannelContext == true }),
			(.fileHost, { session?.supportInfo.fileHost != nil }),
		]

		return checks.allSatisfy { requirement, isMet in
			requirements.contains(requirement) == false || isMet()
		}
	}

	private var permissions: ChannelActionPermissions {
		ChannelActionPermissions(channel: conversation, session: session)
	}

	private var hasOtherChannel: Bool {
		session?.conversationList.contains { $0 !== conversation && $0.isChannel } == true
	}
}
