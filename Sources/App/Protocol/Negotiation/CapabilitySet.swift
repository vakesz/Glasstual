// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Opaque capability identifiers used by the session's negotiated-capability registry.
nonisolated struct CapabilitySet: OptionSet, Hashable, Sendable {
	let rawValue: UInt

	static let awayNotify = Self(rawValue: 1 << 0)
	static let batch = Self(rawValue: 1 << 1)
	static let echoMessage = Self(rawValue: 1 << 2)
	static let isIdentifiedWithSASL = Self(rawValue: 1 << 5)
	static let isInSASLNegotiation = Self(rawValue: 1 << 6)
	static let monitorCommand = Self(rawValue: 1 << 7)
	static let multiPrefix = Self(rawValue: 1 << 8)
	static let playback = Self(rawValue: 1 << 9)
	static let serverTime = Self(rawValue: 1 << 10)
	static let userhostInNames = Self(rawValue: 1 << 11)
	static let watchCommand = Self(rawValue: 1 << 12)
	static let zncCertInfoModule = Self(rawValue: 1 << 13)
	static let zncSelfMessage = Self(rawValue: 1 << 14)
	static let changeHost = Self(rawValue: 1 << 15)
	static let messageTags = Self(rawValue: 1 << 16)
	static let capNotify = Self(rawValue: 1 << 17)
	static let standardReplies = Self(rawValue: 1 << 18)
	static let chatHistory = Self(rawValue: 1 << 19)
	static let readMarker = Self(rawValue: 1 << 20)
	static let labeledResponse = Self(rawValue: 1 << 21)
	/// The `sasl` capability itself. Whether an exchange is running or has
	/// succeeded is ``isInSASLNegotiation`` and ``isIdentifiedWithSASL``.
	static let saslGeneric = Self(rawValue: 1 << 22)
	static let zncServerTime = Self(rawValue: 1 << 25)
	static let zncServerTimeISO = Self(rawValue: 1 << 26)
	static let zncPlaybackModule = Self(rawValue: 1 << 27)
	static let accountNotify = Self(rawValue: 1 << 28)
	static let extendedJoin = Self(rawValue: 1 << 29)
	static let accountTag = Self(rawValue: 1 << 30)
	static let setName = Self(rawValue: 1 << 31)
	static let inviteNotify = Self(rawValue: 1 << 32)
	static let extendedMonitor = Self(rawValue: 1 << 33)
	static let preAway = Self(rawValue: 1 << 34)
	static let noImplicitNames = Self(rawValue: 1 << 35)
	static let messageRedaction = Self(rawValue: 1 << 36)
	static let multiline = Self(rawValue: 1 << 37)
	static let channelRename = Self(rawValue: 1 << 38)
	static let bouncerNetworks = Self(rawValue: 1 << 39)
	static let bouncerNetworksNotify = Self(rawValue: 1 << 40)
	static let extendedISupport = Self(rawValue: 1 << 41)
	static let accountRegistration = Self(rawValue: 1 << 42)
	static let metadata = Self(rawValue: 1 << 43)
}
