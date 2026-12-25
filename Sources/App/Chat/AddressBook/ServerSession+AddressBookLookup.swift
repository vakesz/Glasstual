// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	func isUserMuted(nickname: String) -> Bool {
		let hostmask = findUser(nickname)?.hostmask ?? "\(nickname)!*@*"
		return findAddressBookEntry(forHostmask: hostmask)?.muteMessages == true
	}

	/// A quick mute follows the nickname, including when the sender has left.
	/// It does not discard messages or broaden to other users on the same host.
	func setUserMuted(_ muted: Bool, nickname: String) {
		guard nickname.isHostmaskNickname(on: self), !nicknameIsMyself(nickname), isTerminating == false,
		      isUserMuted(nickname: nickname) != muted else { return }
		var newConfig = config
		if muted {
			let mask = AddressBookEntryMatcher.escapedGlobLiteral(nickname) + "!*@*"
			var entry = AddressBookEntry(hostmask: mask)
			entry.muteMessages = true
			newConfig.ignoreList.append(entry)
		} else {
			let hostmask = findUser(nickname)?.hostmask ?? "\(nickname)!*@*"
			newConfig.ignoreList = newConfig.ignoreList.compactMap { entry in
				let matcher = AddressBookEntryMatcher(
					entryType: entry.entryType, hostmask: entry.hostmask, caseMapping: supportInfo.caseMapping
				)
				guard entry.muteMessages, matcher.matches(hostmask: hostmask) else { return entry }
				var unmuted = entry
				unmuted.muteMessages = false
				return unmuted.ignoresEvents || unmuted.trackUserActivity ? unmuted : nil
			}
		}
		updateConfig(newConfig)
		if let chatSession, chatSession.sessions.contains(where: { $0 === self }) {
			chatSession.save()
		}
	}

	func findIgnores(forHostmask hostmask: String) -> [AddressBookEntry] {
		addressBookMatchCache.findIgnores(
			forHostmask: hostmask, in: config.ignoreList, caseMapping: supportInfo.caseMapping
		)
	}

	func findUserTrackingAddressBookEntry(forNickname nickname: String) -> AddressBookEntry? {
		AddressBookLookupPolicy.userTrackingEntry(
			in: findAddressBookEntry(
				forHostmask: AddressBookLookupPolicy.trackingHostmask(forNickname: nickname)
			)
		)
	}

	func findAddressBookEntry(forHostmask hostmask: String) -> AddressBookEntry? {
		addressBookMatchCache.findAddressBookEntry(
			forHostmask: hostmask, in: config.ignoreList, caseMapping: supportInfo.caseMapping
		)
	}

	func clearAddressBookCache() {
		addressBookMatchCache.clearCachedMatches()
	}

	func clearAddressBookCache(forHostmask hostmask: String) {
		for cacheKey in AddressBookLookupPolicy.cacheKeys(forHostmask: hostmask) {
			addressBookMatchCache.clearCachedMatches(forHostmask: cacheKey)
		}
	}
}
