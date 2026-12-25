// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What ``PresenceTracker`` needs of the session besides ``SessionContext``.
protocol PresenceHost: SessionContext {
	var conversationList: [Conversation] { get }
	/// The address book of the connection: ignores, mutes and tracked people.
	var addressBookEntries: [AddressBookEntry] { get }
	/// Whether the server reports people signing on and off by itself.
	var supportsAdvancedTracking: Bool { get }
	var isBrokenIRCdKnownAsTwitch: Bool { get }

	func findUserTrackingAddressBookEntry(forNickname nickname: String) -> AddressBookEntry?
	/// How many bytes the parameters of `command` may take after the fixed ones.
	func outboundParameterBudget(forCommand command: String, fixedArguments: [String]) -> Int
	/// Tells the user about a person the address book tracks.
	func notifyTrackedPresence(of nickname: String, text: String)
}

/// What ``WhoPoller`` needs of the session besides ``SessionContext``.
protocol WhoPollingHost: SessionContext {
	var conversationList: [Conversation] { get }
	var isBrokenIRCdKnownAsTwitch: Bool { get }
	/// Whether the user lets the session ask channels who is in them.
	var sendsWhoRequestsToChannels: Bool { get }
}
