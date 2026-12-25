// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Opaque capability identifiers used by the session's negotiated-capability registry.
public nonisolated struct CapabilitySet: OptionSet, Hashable, Sendable {
	public let rawValue: UInt

	public nonisolated init(rawValue: UInt) {
		self.rawValue = rawValue
	}

	public static let awayNotify = Self(rawValue: 1 << 0)
	public static let batch = Self(rawValue: 1 << 1)
	public static let echoMessage = Self(rawValue: 1 << 2)
	public static let isIdentifiedWithSASL = Self(rawValue: 1 << 5)
	public static let monitorCommand = Self(rawValue: 1 << 7)
	public static let multiPrefix = Self(rawValue: 1 << 8)
	public static let playback = Self(rawValue: 1 << 9)
	public static let serverTime = Self(rawValue: 1 << 10)
	public static let userhostInNames = Self(rawValue: 1 << 11)
	public static let watchCommand = Self(rawValue: 1 << 12)
	public static let zncCertInfoModule = Self(rawValue: 1 << 13)
	public static let zncSelfMessage = Self(rawValue: 1 << 14)
	public static let changeHost = Self(rawValue: 1 << 15)
	public static let messageTags = Self(rawValue: 1 << 16)
	public static let capNotify = Self(rawValue: 1 << 17)
	public static let standardReplies = Self(rawValue: 1 << 18)
	public static let chatHistory = Self(rawValue: 1 << 19)
	public static let readMarker = Self(rawValue: 1 << 20)
	public static let labeledResponse = Self(rawValue: 1 << 21)
	/// The `sasl` capability itself. Whether an exchange has succeeded is
	/// ``isIdentifiedWithSASL``.
	public static let saslGeneric = Self(rawValue: 1 << 22)
	public static let zncServerTime = Self(rawValue: 1 << 25)
	public static let zncServerTimeISO = Self(rawValue: 1 << 26)
	public static let zncPlaybackModule = Self(rawValue: 1 << 27)
	public static let accountNotify = Self(rawValue: 1 << 28)
	public static let extendedJoin = Self(rawValue: 1 << 29)
	public static let accountTag = Self(rawValue: 1 << 30)
	public static let setName = Self(rawValue: 1 << 31)
	public static let inviteNotify = Self(rawValue: 1 << 32)
	public static let extendedMonitor = Self(rawValue: 1 << 33)
	public static let preAway = Self(rawValue: 1 << 34)
	public static let noImplicitNames = Self(rawValue: 1 << 35)
	public static let messageRedaction = Self(rawValue: 1 << 36)
	public static let multiline = Self(rawValue: 1 << 37)
	public static let channelRename = Self(rawValue: 1 << 38)
	public static let bouncerNetworks = Self(rawValue: 1 << 39)
	public static let bouncerNetworksNotify = Self(rawValue: 1 << 40)
	public static let extendedISupport = Self(rawValue: 1 << 41)
	public static let accountRegistration = Self(rawValue: 1 << 42)
	public static let metadata = Self(rawValue: 1 << 43)
	public static let eventPlayback = Self(rawValue: 1 << 44)
}
