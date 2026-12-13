// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerSession {
	var networkName: String? {
		supportInfo.networkNameFormatted
	}

	/** The name this connection is shown under, wherever it is named.

	 The reader named the connection, and that name is what the sidebar lists
	 it as, so every title, subtitle, menu and notification says the same. The
	 name the server announces stands in only for a connection without one. */
	var networkNameAlt: String {
		Self.displayName(connectionName: config.connectionName, announcedNetworkName: networkName)
	}

	nonisolated static func displayName( // nonisolated: pure
		connectionName: String,
		announcedNetworkName: String?
	) -> String {
		connectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			? announcedNetworkName ?? ""
			: connectionName
	}

	var serverAddress: String? {
		supportInfo.serverAddress ?? socket?.config.serverAddress ?? endpoints.current?.serverAddress
	}

	var isReconnecting: Bool {
		reconnect.timer.isActive
	}

	var isSecured: Bool {
		socket?.isSecured ?? false
	}

	var zncBouncerCertificateChainData: Data? {
		guard znc.isConnected,
		      znc.isSendingCertificateInfo == false,
		      let certificateData = znc.certificateChainText
		else { return nil }
		return certificateData.data(using: .ascii)
	}
}

/// Who the server says this connection is.
struct SessionIdentity {
	/// The nickname the server assigned, or `nil` before it has assigned one.
	var assignedNickname: String?
	/// The user's own `nick!user@host`, as the server last reported it.
	var hostmask: String?
	var isIRCop = false
	/// The services account the server last reported the session logged in to,
	/// or `nil` while it is not logged in.
	var account: String?
}

/// The name questions a connection answers with its own ISUPPORT: whether a
/// name is the local user's, how the server folds it, and what kind of name
/// it is.
extension ServerSession {
	func messageIsFromMyself(_ message: Message) -> Bool {
		nicknameIsMyself(message.senderNickname ?? "")
	}

	func nicknameIsMyself(_ nickname: String) -> Bool {
		casefoldNickname(userNickname) == casefoldNickname(nickname)
	}

	func casefoldNickname(_ nickname: String) -> String {
		supportInfo.casefoldString(nickname)
	}

	func stringIsNickname(_ string: String) -> Bool {
		string.isHostmaskNickname(on: self) && string.isChannelName(on: self) == false
	}

	func stringIsChannelName(_ string: String) -> Bool {
		string.isChannelName(on: self)
	}

	func stringIsChannelNameOrZero(_ string: String) -> Bool {
		stringIsChannelName(string) || string == "0"
	}
}

/** The "Server Traffic" window: every line this connection reads or writes.

 A diagnostic transcript people paste into bug reports, so what is printed is
 the wire line with its credentials masked. */
extension ServerSession {
	func createRawDataLogConsole() {
		guard !isTerminating, rawDataLogConsole == nil,
		      let console = findConversationOrCreate("Server Traffic", isConsole: true)
		else { return }

		rawDataLogConsole = console
		output?.select(console)
		rawDataLog(String(localized: .IRC.serverTrafficWillBeOutput))
	}

	func destroyRawDataLogConsole() {
		guard !isTerminating, let console = rawDataLogConsole else { return }
		chatSession?.destroyConversation(console)
	}

	func rawDataLog(_ data: String) {
		guard !isTerminating else { return }
		printDebugInformation(data, in: rawDataLogConsole)
	}

	/** Outgoing traffic is the half that carries the user's credentials —
	 `PASS`, `AUTHENTICATE`, `OPER` and a NickServ `IDENTIFY` all put one on the
	 wire — and this window is a transcript people paste into bug reports, so
	 the secret is masked before it is printed while the command stays legible. */
	func rawDataLogOutgoingTraffic(_ data: String) {
		guard rawDataLogConsole != nil else { return }
		rawDataLog("<< \(WireRedaction.redactedRawChatLine(data))")
	}

	/// Incoming traffic carries them too: `echo-message` sends the session's own
	/// `IDENTIFY` back to it, and a bouncer replays what the session sent. The
	/// source prefix and tags are kept, so the same masking applies.
	func rawDataLogIncomingTraffic(_ data: String) {
		guard rawDataLogConsole != nil else { return }
		rawDataLog(">> \(WireRedaction.redactedRawChatLine(data))")
	}
}

/// What a newly printed line does to a conversation's unread and highlight
/// badges. The counters themselves live on ``ChatItem``; these decide when
/// they move and who is told.
extension ServerSession {
	private func conversationIsSelectedInKeyWindow(_ conversation: Conversation, output: any ServerSessionPresenting) -> Bool {
		output.isKeyWindow && output.isItemSelected(conversation)
	}

	func setHighlightState(for conversation: Conversation) {
		guard let output, conversationIsSelectedInKeyWindow(conversation, output: output) == false else { return }

		conversation.nicknameHighlightCount += 1
		environment.services.updateDockBadge()
		output.reloadChatItem(conversation)
	}

	/** Raises the unread counts by `count`, which defaults to the single line
	 that is raising them.

	 A larger count belongs to the one caller that learns about several unread
	 lines at once: a read marker the server sends names a point, and everything
	 a person said after it is unread. */
	func setUnreadState(for conversation: Conversation, isHighlight: Bool = false, count: Int = 1) {
		assert(count >= 1, "An unread badge counts at least one line")

		let count = max(1, count)

		guard let output, conversationIsSelectedInKeyWindow(conversation, output: output) == false else { return }

		/* A direct conversation always counts on the dock badge; a channel does so
		 only when the user asked for public messages to be counted there. */
		if conversation.isChannel == false || environment.settings.displayPublicMessageCountOnDockBadge {
			conversation.dockUnreadCount += count
			environment.services.updateDockBadge()
		}

		conversation.unreadCount += count

		if isHighlight || conversation.config.showsUnreadCount {
			output.refreshMessageCount(for: conversation)
		}
	}
}

/** The longest nickname a name read on `session` may have.

 ISUPPORT `NICKLEN` is how long a nickname the server lets *this* session
 register, and it says nothing binding about the names it relays: services, a
 bouncer's module users and other servers' users across a link routinely exceed
 it. Used as a hard limit, a longer nickname failed to parse as a user and the
 whole prefix was read as a server. So the advertised length only ever widens
 the default, never narrows it. */
@MainActor
func maximumHostmaskNicknameLength(on session: ServerSession?) -> Int {
	let advertised = session?.supportInfo.maximumNicknameLength ?? 0
	return max(Int(clamping: advertised), defaultHostmaskNicknameLength)
}

/** The same questions, narrowed by what one connection advertised.

 Each of these reads ISUPPORT off the session, so none is a pure function of its
 arguments and none belongs in the `nonisolated` extension above. */
extension String {
	/// The receiver parsed as a hostmask, bounding the nickname by whatever
	/// length `session` advertised in its ISUPPORT.
	func hostmask(on session: ServerSession?) -> Hostmask? {
		Hostmask(
			parsing: self,
			maximumNicknameLength: maximumHostmaskNicknameLength(on: session)
		)
	}

	func isHostmaskNickname(on session: ServerSession?) -> Bool {
		Hostmask.isValidNickname(
			self,
			maximumLength: maximumHostmaskNicknameLength(on: session)
		)
	}

	func isChannelName(on session: ServerSession) -> Bool {
		guard isEmpty == false else {
			return false
		}

		let channelNamePrefixes = session.supportInfo.channelNamePrefixes
		let firstCharacter = String(prefix(1))

		return hasPrefix("~#") || channelNamePrefixes.contains(firstCharacter)
	}
}
