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

/** The longest nickname a name read on `session` may have.

 ISUPPORT `NICKLEN` is how long a nickname the server lets *this* session
 register, and it says nothing binding about the names it relays: services, a
 bouncer's module users and other servers' users across a link routinely exceed
 it. Used as a hard limit, a longer nickname would fail to parse as a user and
 the whole prefix would be read as a server. So the advertised length only ever
 widens the default, never narrows it. */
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
