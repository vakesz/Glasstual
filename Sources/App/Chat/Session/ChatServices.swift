// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Dependencies supplied by the application. Presentation delegates are borrowed;
/// the certificate presenter and transport-security store are owned.
@MainActor
final class ChatServices {
	weak var output: (any ServerSessionPresenting)?
	/// The sheets and windows that are about one connection or channel.
	weak var sessionWindows: (any SessionWindowPresenting)?
	/// Where questions are asked: as alerts, or in the conversation.
	weak var prompts: (any PromptPresenting)?
	weak var menu: (any MenuPresenting)?
	/// `/serverconfig`, `/channelconfig` and `/setcolor` with a colour.
	weak var configurationCommands: (any ConfigurationCommanding)?
	weak var channelList: (any ChannelListPresenting)?
	weak var applicationState: (any ApplicationStatePresenting)?
	weak var notifications: (any UserNotificationPresenting)?
	weak var messageRules: (any MessageRuleFiltering)?
	/// The list of messages that mentioned the reader.
	weak var mentions: (any MentionRecording)?
	weak var chatSession: ChatSession?

	/// Runs the user script that claims `command` and answers whether one did.
	var runScript: @MainActor (
		_ command: String,
		_ input: String,
		_ target: String?,
		_ session: ServerSession
	) -> Bool = { _, _, _, _ in false }

	/// The loaded theme's resolved nickname format.
	var themeNicknameFormat: @MainActor () -> String = { NicknameFormat.default }

	var updateDockBadge: @MainActor () -> Void = {}

	/// Opens one of the windows a connection's account is set up in.
	var openAccountWindow: @MainActor (ServerSession, AccountWindow) -> Void = { _, _ in }

	/// A conversation was muted or unmuted, or its mute has another end.
	var conversationMuteDidChange: @MainActor () -> Void = {}

	/// Every file transfer of every connection, and the way to the feature that
	/// shows them.
	let fileTransfers: DCCFileTransferRegistry

	/// Where credentials the session saves on its own go, such as a password
	/// an account registration created.
	var credentialPersistence: KeychainPersistence

	/// The lines stored for every conversation. Services made without one have
	/// a history with no database behind it.
	private(set) lazy var scrollback = Scrollback(location: nil)

	/// The queue every transcript file is written through.
	let fileLogs: FileLogCommands

	var connectToServer: @MainActor (ServerConnectionRequest) -> Void

	let certificates: (any CertificatePresenting)?

	/// Shared across sessions because STS policies apply to hosts.
	let stsPolicies: STSPolicyStore

	/// The certificates and older cipher suites the user agreed to, by server.
	let serverApprovals: ServerApprovalStore

	/// The key and certificate each network presents on secure DCC connections.
	let dccIdentities: DCCLocalIdentityStore
	/// The secure DCC peer certificates the user decided to trust.
	let dccPeerCertificates: DCCPeerCertificateStore
	/// The address this Mac's DCC offers name.
	let dccAddresses: DCCAddressResolver

	/// Services made without a store keep its values in memory, or nowhere. The
	/// application hands over the stores that write to disk.
	init(
		output: (any ServerSessionPresenting)? = nil,
		sessionWindows: (any SessionWindowPresenting)? = nil,
		prompts: (any PromptPresenting)? = nil,
		menu: (any MenuPresenting)? = nil,
		channelList: (any ChannelListPresenting)? = nil,
		applicationState: (any ApplicationStatePresenting)? = nil,
		notifications: (any UserNotificationPresenting)? = nil,
		messageRules: (any MessageRuleFiltering)? = nil,
		chatSession: ChatSession? = nil,
		certificates: (any CertificatePresenting)? = nil,
		connectToServer: @escaping @MainActor (ServerConnectionRequest) -> Void = { _ in },
		fileTransfers: DCCFileTransferRegistry = DCCFileTransferRegistry(),
		credentialPersistence: KeychainPersistence = KeychainPersistence(),
		scrollback: Scrollback? = nil,
		fileLogs: FileLogCommands = FileLogCommands(),
		stsPolicies: STSPolicyStore = STSPolicyStore(stores: nil),
		serverApprovals: ServerApprovalStore = ServerApprovalStore(stores: nil),
		dccIdentities: DCCLocalIdentityStore = DCCLocalIdentityStore(storage: KeychainDCCIdentityStorage()),
		dccPeerCertificates: DCCPeerCertificateStore = DCCPeerCertificateStore(fileURL: nil),
		dccAddresses: DCCAddressResolver? = nil
	) {
		self.output = output
		self.sessionWindows = sessionWindows
		self.prompts = prompts
		self.menu = menu
		self.channelList = channelList
		self.applicationState = applicationState
		self.notifications = notifications
		self.fileTransfers = fileTransfers
		self.messageRules = messageRules
		self.chatSession = chatSession
		self.stsPolicies = stsPolicies
		self.serverApprovals = serverApprovals
		self.dccIdentities = dccIdentities
		self.dccPeerCertificates = dccPeerCertificates
		self.dccAddresses = dccAddresses ?? DCCAddressResolver()
		self.certificates = certificates
		self.connectToServer = connectToServer
		self.credentialPersistence = credentialPersistence
		self.fileLogs = fileLogs
		if let scrollback {
			self.scrollback = scrollback
		}
	}
}
