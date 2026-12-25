// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One entry of `PREFIX`: a membership mode and the character it is written
/// with. Pairing them means the two halves can never disagree in length.
nonisolated struct UserModePrefix: Sendable, Equatable {
	let modeSymbol: ChannelModeSymbol
	let character: String
}

/** Everything a server has advertised through ISUPPORT, as a value.

 A property's initial value is what the protocol assumes of a server that has
 said nothing about it, so `ISupportTable()` is the table before any 005 and
 after every token has been withdrawn. */
public nonisolated struct ISupportTable: Sendable, Equatable {
	public private(set) var maximumAwayLength: UInt = 0
	public private(set) var maximumChannelNameLength: UInt = 0
	public private(set) var maximumKeyLength: UInt = 0
	public private(set) var maximumKickLength: UInt = 0
	public private(set) var maximumNicknameLength = UInt(ProtocolLimits.defaultNicknameMaximumLength)
	public private(set) var maximumTopicLength: UInt = 0
	/// `MODES`: how many parameterised changes one `MODE` takes. Zero is the
	/// server naming no limit.
	public private(set) var maximumModeCount = UInt(ProtocolLimits.defaultModesPerCommand)
	public private(set) var maximumLineLength: UInt = 0
	/// `MAXTARGETS`: how many targets any command not named by `TARGMAX` takes.
	/// Zero is the server naming no limit, and `nil` is it never having sent
	/// the token.
	private(set) var maximumTargets: UInt?
	/// `MONITOR=`: how many entries the server's monitor list holds, or zero
	/// when it advertised the token without a count.
	public private(set) var maximumMonitorEntries: UInt = 0
	/// `WATCH=`: the same ceiling for the older watch list.
	public private(set) var maximumWatchEntries: UInt = 0
	public private(set) var chatHistoryMaximumLines: UInt = 0

	public private(set) var silenceSupported = false
	public private(set) var whoxSupported = false
	public private(set) var utf8Only = false
	/// `draft/ACCOUNTREQUIRED`: only users signed in to an account may connect.
	public private(set) var requiresAccount = false

	public private(set) var channelNamePrefixes: [String] = ["#"]
	private(set) var statusMessagePrefixCharacters: [String] = []
	public private(set) var extendedBanPrefix: String?
	public private(set) var extendedBanTypes: [String] = []
	/// `ACCOUNTEXTBAN=`: the names an account extended ban goes by, such as
	/// `account` for `~account:name`, in the order the server lists them.
	public private(set) var accountExtendedBanNames: [String] = []
	public private(set) var extendedListTokens: [String] = []
	private(set) var clientTagDenyList: [String] = []

	/// `MSGREFTYPES`. A server that sends none takes both reference types.
	public private(set) var chatHistoryReferences = ChatHistoryReferenceSupport()

	/// `CHANLIMIT`, keyed by channel prefix.
	public private(set) var channelLimits: [Character: UInt] = [:]
	/// `MAXLIST`, keyed by list mode.
	private(set) var maximumListEntries: [ChannelModeSymbol: UInt] = [:]
	/// `TARGMAX`, keyed by uppercased command name. Zero is an empty limit,
	/// which the specification reads as "no limit"; a command the server did
	/// not name has no entry.
	private(set) var maximumTargetsByCommand: [String: UInt] = [:]

	/// `PREFIX`, highest rank first. Every server is assumed to have op and
	/// voice until it says otherwise.
	private(set) var userModePrefixPairs = [
		UserModePrefix(modeSymbol: "o", character: "@"),
		UserModePrefix(modeSymbol: "v", character: "+"),
	]
	/// `CHANMODES` as advertised, without the modes `PREFIX` names.
	private var advertisedChannelModeKinds: [ChannelModeSymbol: ChannelModeKind] = [:]

	private(set) var banExceptionModeSymbol: ChannelModeSymbol?
	private(set) var inviteExceptionModeSymbol: ChannelModeSymbol?
	public private(set) var botModeSymbol: ChannelModeSymbol?

	public private(set) var networkName: String?
	/// `ICON=`: where the network publishes its icon. Only an `http` or `https`
	/// address with a host is kept; anything else reads as no icon.
	public private(set) var networkIconURL: URL?
	/// `soju.im/FILEHOST=`: where the server takes uploaded files.
	public private(set) var fileHost: FileHostAddress?
	public private(set) var caseMapping: ISupportCaseMapping = .rfc1459

	/** What class the server put each channel mode in, and therefore whether the
	 mode carries a parameter.

	 `CHANMODES` never lists the `PREFIX` modes, so they are laid over it. A mode
	 in both is a prefix mode for as long as `PREFIX` names it. */
	public var channelModeKinds: [ChannelModeSymbol: ChannelModeKind] {
		var kinds = advertisedChannelModeKinds

		for symbol in userModePrefixPairs.map(\.modeSymbol) {
			kinds[symbol] = .userPrefix
		}

		return kinds
	}

	public var chatHistorySupportsTimestamps: Bool {
		chatHistoryReferences.timestamps
	}

	var chatHistorySupportsMessageIdentifiers: Bool {
		chatHistoryReferences.messageIdentifiers
	}
}

// MARK: - Applying what a token says

nonisolated extension ISupportTable {
	/// Records one change read from a token. A change that asks for a capability
	/// holds no value, so it leaves the table as it is.
	mutating func apply(_ change: ISupportChange) {
		switch change {
		case let .count(count, value):
			set(count, to: value)
		case let .names(names, words):
			set(names, to: words)
		case let .modeSymbol(letter, symbol):
			set(letter, to: symbol)
		case let .feature(feature):
			enable(feature)
		case let .caseMapping(mapping):
			caseMapping = mapping
		case let .channelModeKinds(kinds):
			advertisedChannelModeKinds = kinds
		case let .channelNamePrefixes(prefixes):
			channelNamePrefixes = prefixes
		case let .networkIcon(url):
			networkIconURL = url
		case let .fileHost(address):
			fileHost = address
		case let .networkName(name):
			networkName = name
		case let .userModePrefixes(modeSymbols, characters):
			userModePrefixPairs = zip(modeSymbols, characters).map(UserModePrefix.init)
		case let .statusMessagePrefixCharacters(characters):
			statusMessagePrefixCharacters = characters
		case let .channelLimits(limits):
			channelLimits = limits
		case let .clientTagDenyList(tags):
			clientTagDenyList = tags
		case let .chatHistoryReferences(references):
			chatHistoryReferences = references
		case let .extendedBan(prefix, types):
			extendedBanPrefix = prefix
			extendedBanTypes = types
		case let .maximumListEntries(entries):
			maximumListEntries = entries
		case let .maximumTargetsByCommand(targets):
			maximumTargetsByCommand = targets
		case .enablesCapability, .legacyCapability:
			break
		}
	}

	private mutating func set(_ count: ISupportChange.Count, to value: UInt) {
		switch count {
		case .awayLength: maximumAwayLength = value
		case .channelNameLength: maximumChannelNameLength = value
		case .chatHistoryLines: chatHistoryMaximumLines = value
		case .keyLength: maximumKeyLength = value
		case .kickLength: maximumKickLength = value
		case .lineLength: maximumLineLength = value
		case .targets: maximumTargets = value
		case .modes: maximumModeCount = value
		case .monitorEntries: maximumMonitorEntries = value
		case .watchEntries: maximumWatchEntries = value
		case .nicknameLength: maximumNicknameLength = value
		case .topicLength: maximumTopicLength = value
		}
	}

	private mutating func set(_ names: ISupportChange.Names, to words: [String]) {
		switch names {
		case .extendedList: extendedListTokens = words
		case .accountExtendedBan: accountExtendedBanNames = words
		}
	}

	private mutating func set(_ letter: ISupportChange.ModeLetter, to symbol: ChannelModeSymbol) {
		switch letter {
		case .bot: botModeSymbol = symbol
		case .banException: banExceptionModeSymbol = symbol
		case .inviteException: inviteExceptionModeSymbol = symbol
		}
	}

	private mutating func enable(_ feature: ISupportChange.Feature) {
		switch feature {
		case .accountRequired: requiresAccount = true
		case .silence: silenceSupported = true
		case .utf8Only: utf8Only = true
		case .whox: whoxSupported = true
		}
	}
}
