// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

private let identityLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "Identity"
)

enum IdentityPolicy {
	static func account(fromWireValue value: String?) -> String? {
		guard let value, !value.isEmpty, value != "*", value != "0" else { return nil }
		return value
	}

	static func clientTags(from tags: [String: String]) -> [String: String] {
		Dictionary(uniqueKeysWithValues: tags.compactMap { key, value in
			guard key.hasPrefix("+") else { return nil }
			return (String(key.dropFirst()), value)
		})
	}
}

extension ServerSession {
	/// IRCv3 `account-notify`. A server only sends this once the capability is
	/// negotiated, so an unnegotiated one is not evidence of anything.
	func receiveAccountNotify(_ message: Message) {
		guard isCapabilityEnabled(.accountNotify), let wireAccount = message.params.first,
		      let nickname = message.senderNickname else { return }
		let account = IdentityPolicy.account(fromWireValue: wireAccount)
		modifyUser(withNickname: nickname) { $0.account = account }
		presence.recordMonitoredActivity(of: nickname, away: nil)
	}

	func receiveAwayNotifyCapability(_ message: Message) {
		guard isCapabilityEnabled(.awayNotify), let nickname = message.senderNickname else { return }
		let isAway = !message.sequence.isEmpty
		modifyUser(withNickname: nickname, asAway: isAway, wireText: isAway ? message.sequence : nil)
		presence.recordMonitoredActivity(of: nickname, away: isAway)
	}

	/// IRCv3 `setname`, gated the same way `account-notify` is.
	func receiveSetName(_ message: Message) {
		guard isCapabilityEnabled(.setName), let realName = message.params.first, let nickname = message.senderNickname else { return }
		modifyUser(withNickname: nickname) { $0.realName = realName }
	}

	/// IRCv3 `chghost`, gated the same way `account-notify` is: a hostmask
	/// rewrite nobody negotiated is not one to believe.
	func receiveChangeHost(_ message: Message) {
		guard isCapabilityEnabled(.changeHost), message.params.count == 2, let nickname = message.senderNickname else { return }
		let username = message.params[0]
		guard username.isHostmaskUsername else {
			identityLogger.error("CHGHOST contains an improperly formatted username")
			return
		}
		let address = message.params[1]
		guard address.isHostmaskAddress else {
			identityLogger.error("CHGHOST contains an improperly formatted address")
			return
		}
		modifyUser(withNickname: nickname) {
			$0.username = username
			$0.address = address
		}
		presence.recordMonitoredActivity(of: nickname, away: nil)
	}

	/** IRCv3 `account-tag` and the ISUPPORT `BOT` token's `bot` tag.

	 Each is read under the same rule as `account-notify`: only a server that
	 negotiated the capability, or advertised the token, is saying anything by
	 sending the tag. Without that, a tag on a relayed line is whatever a
	 bouncer, a server that does not filter client tags, or the peer put there,
	 and an account name or bot flag taken from it is a claim nobody checked. */
	func updateUserIdentity(fromMessageTags message: Message) {
		guard !message.sender.isServer, let nickname = message.senderNickname, !nickname.isEmpty else { return }
		let account = isCapabilityEnabled(.accountTag) ? message.senderAccount : nil
		let isBot = supportInfo.botModeSymbol != nil && message.messageTags?["bot"] != nil
		guard account != nil || isBot else { return }

		modifyUser(withNickname: nickname) { mutableUser in
			if let account {
				mutableUser.account = IdentityPolicy.account(fromWireValue: account)
			}
			if isBot {
				mutableUser.isBot = true
			}
		}
	}
}
