// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

typealias SupportInfo = IRCProtocol.ISupport

@MainActor
@Suite("ISUPPORT parsing")
struct ISupportTests {
	@Test(
		"Parsed byte budgets reach AWAY, KICK and TOPIC consumers",
		arguments: [UInt(0), 3, UInt(Int.max), UInt(Int.max) + 1, UInt.max]
	)
	func lengthBudgetsReachCommandConsumers(_ limit: UInt) {
		let fixture = ChatEnvironmentFixture(settings: ChatSettings())
		let awaySession = fixture.chatSession.createSession(with: ServerConfig())
		awaySession.isLoggedIn = true
		awaySession.supportInfo.processConfigurationData("AWAYLEN=\(limit)")
		awaySession.sendCommand("AWAY \u{e9}\u{e9}ab", completeTarget: false, target: nil)
		let expected = limit == 3 ? "\u{e9}" : "\u{e9}\u{e9}ab"
		#expect(awaySession.away.message == expected)

		let session = TestServerSession()
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("KICKLEN=\(limit) TOPICLEN=\(limit)")
		session.sendCommand("KICK #test nick \u{e9}\u{e9}ab", completeTarget: false, target: nil)
		session.sendCommand("TOPIC #test \u{e9}\u{e9}ab", completeTarget: false, target: nil)
		#expect(session.sentLines.compactMap { $0 as? String } == [
			"KICK #test nick :\(expected)",
			"TOPIC #test :\(expected)",
		])
	}

	/// NICKLEN is what the server lets this session register, not a promise
	/// about every name it relays, so it only ever widens how long a nickname
	/// is read. Taken as a hard limit, a longer nickname made the whole prefix
	/// read as a server.
	@Test(
		"Parsed NICKLEN never narrows how names and sender prefixes are read",
		arguments: [UInt(3), 8, UInt(Int.max), UInt(Int.max) + 1, UInt.max]
	)
	func nicknameLimitsReachNameConsumers(_ limit: UInt) throws {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("NICKLEN=\(limit)")
		#expect(session.stringIsNickname("alice"))
		#expect("alice!u@host".hostmask(on: session)?.nickname == "alice")
		let message = try #require(Message(line: ":alice!u@host PRIVMSG #test :hello", on: session))
		#expect(message.sender.isServer == false)
		#expect(message.senderNickname == "alice")
		#expect("alice".padNickname(
			withCharacter: 95,
			maximumLength: session.supportInfo.maximumNicknameLength
		)
			== (limit == 3 ? "al_" : "alice_"))
	}

	/// `NICKLEN` counts bytes, and a cut never lands inside a character.
	@Test("A padded nickname stays within the byte limit", arguments: [
		("alice", UInt(5), "alic_"),
		("al___", 5, "a____"),
		("\u{e9}\u{e9}", 5, "\u{e9}\u{e9}_"),
		("\u{e9}\u{e9}", 4, "\u{e9}_"),
		("\u{e9}\u{e9}", 3, "\u{e9}_"),
	])
	func paddingCountsBytes(_ nickname: String, _ limit: UInt, _ expected: String) {
		let padded = nickname.padNickname(withCharacter: 95, maximumLength: limit)

		#expect(padded == expected)
		#expect((padded?.utf8.count ?? .max) <= Int(limit))
	}

	@Test("A nickname already made of padding cannot be padded further")
	func paddingRunsOut() {
		#expect("___".padNickname(withCharacter: 95, maximumLength: 3) == nil)
	}

	@Test("A NICKLEN wider than the default lets a longer nickname parse as a user", arguments: [true, false])
	func widerNicknameLimitWidensParsing(_ advertisesWiderLimit: Bool) throws {
		let session = TestServerSession()
		if advertisesWiderLimit {
			session.supportInfo.processConfigurationData("NICKLEN=64")
		}
		let nickname = String(repeating: "n", count: 60)
		let message = try #require(Message(line: ":\(nickname)!u@host PRIVMSG #test :hello", on: session))

		#expect(message.sender.isServer == (advertisesWiderLimit == false))
	}

	@Test(
		"Server target counts are bounded before conversion and slicing",
		arguments: [UInt(0), 1, 2, UInt(Int.max), UInt(Int.max) + 1, UInt.max]
	)
	func targetCountsReachTheChunkingConsumer(_ limit: UInt) {
		let info = supportInfoWithConfiguration("TARGMAX=PRIVMSG:\(limit)")
		let targets = ["a", "b", "c", "d", "e"]
		// A limit of zero says nothing usable, and no count limit is left.
		let expected = limit == 1 ? targets.map { [$0] }
			: limit == 2 ? [["a", "b"], ["c", "d"], ["e"]] : [targets]

		#expect(info.groupsMultipleTargets(forCommand: "PRIVMSG") == (limit > 1))
		#expect(info.maximumTargets(forCommand: "PRIVMSG") == limit)
		#expect(WireBatching
			.chunkTargets(targets, limit: info.maximumTargets(forCommand: "PRIVMSG")) == expected)
		#expect(WireBatching.chunkTargets([], limit: info.maximumTargets(forCommand: "PRIVMSG")).isEmpty)
	}

	/// The PRECIS mapping folds all of Unicode and normalises to NFC, and
	/// does not apply the rfc1459 bracket-to-brace pairs.
	@Test("CASEMAPPING=rfc7613 folds Unicode case, normalises to NFC and keeps brackets")
	func rfc7613FoldsUnicodeCaseAndNormalises() {
		let supportInfo = supportInfoWithConfiguration("CASEMAPPING=rfc7613")

		#expect(supportInfo.casefoldString("Alice[]\\~") == "alice[]\\~")
		#expect(supportInfo.casefoldString("[Alice]") != supportInfo.casefoldString("{alice}"))
		/* `String` equality ignores normalisation, so compare the scalars. */
		for name in ["\u{C0}\u{C9}", "A\u{300}E\u{301}"] {
			#expect(Array(supportInfo.casefoldString(name).unicodeScalars) == ["\u{E0}", "\u{E9}"])
		}
	}

	@Test(
		"Token values have their \\xHH escapes decoded",
		arguments: [
			("NETWORK=Example\\x20Network", "Example Network"),
			("NETWORK=Back\\x5Cslash\\x3Dequals", "Back\\slash=equals"),
			("NETWORK=Caf\\xC3\\xA9", "Caf\u{e9}"),
			("NETWORK=Not\\xZZescaped", "Not\\xZZescaped"),
			("NETWORK=Trailing\\x2", "Trailing\\x2"),
		]
	)
	func tokenValueEscapesAreDecoded(_ configuration: String, _ networkName: String) {
		let supportInfo = supportInfoWithConfiguration(configuration)

		#expect(supportInfo.networkName == networkName)
	}

	@Test("The limit tokens set the channel, target and list ceilings, and chunking respects them")
	func limitTokensAndTargetChunking() {
		let supportInfo =
			supportInfoWithConfiguration("CHANLIMIT=#&:50,+: TARGMAX=privmsg:4,JOIN: MAXTARGETS=3 MAXLIST=beI:60")

		#expect(supportInfo.channelLimit(forChannelNamed: "#chat") == 50)
		#expect(supportInfo.channelLimit(forChannelNamed: "&local") == 50)
		#expect(supportInfo.channelLimit(forChannelNamed: "+modeless") == 0)
		#expect(supportInfo.maximumTargets(forCommand: "PRIVMSG") == 4)
		#expect(supportInfo.maximumTargets(forCommand: "notice") == 3)
		#expect(supportInfo.maximumTargets(forCommand: "join") == 0)
		#expect(supportInfo.maximumListEntries(forModeSymbol: ChannelModeSymbol("b")) == 60)
		#expect(supportInfo.maximumListEntries(forModeSymbol: ChannelModeSymbol("I")) == 60)

		let targets = ["a", "b", "c", "d", "e"]

		#expect(WireBatching.chunkTargets(targets, limit: 2) == [["a", "b"], ["c", "d"], ["e"]])

		#expect(WireBatching.chunkTargets(targets, limit: 0) == [targets])
	}

	@Test("MSGREFTYPES restricts timestamp requests and resets with its advertisement", arguments: [
		("timestamp", true), ("msgid,timestamp", true), ("msgid", false),
		("unknown,timestamp", true), ("unknown", false), ("", false),
	])
	func historyReferenceTypes(_ advertised: String, _ supportsTimestamps: Bool) {
		let supportInfo = SupportInfo()
		#expect(supportInfo.chatHistorySupportsTimestamps)
		supportInfo.processConfigurationData("MSGREFTYPES=\(advertised)")
		#expect(supportInfo.chatHistorySupportsTimestamps == supportsTimestamps)
		supportInfo.processConfigurationData("-MSGREFTYPES")
		#expect(supportInfo.chatHistorySupportsTimestamps)
		supportInfo.processConfigurationData("MSGREFTYPES=msgid")
		supportInfo.reset()
		#expect(supportInfo.chatHistorySupportsTimestamps)
	}

	@Test("CLIENTTAGDENY matches opaque case-sensitive tag names")
	func clientTagDenialIsCaseSensitive() {
		let blocked = supportInfoWithConfiguration("CLIENTTAGDENY=typing")
		#expect(blocked.isClientTagDenied("typing"))
		#expect(blocked.isClientTagDenied("Typing") == false)
		let exempted = supportInfoWithConfiguration("CLIENTTAGDENY=*,-typing")
		#expect(exempted.isClientTagDenied("typing") == false)
		#expect(exempted.isClientTagDenied("Typing"))
	}

	@Test("EXTBAN splits into its prefix and the types the server offers")
	func extendedBanTokenSeparatesPrefixAndTypes() {
		let supportInfo = supportInfoWithConfiguration("EXTBAN=$,ac")

		#expect(supportInfo.extendedBanPrefix == "$")
		#expect(supportInfo.extendedBanTypes == ["a", "c"])

		#expect(supportInfo.descriptionForExtendedBanMask("$a:account") != nil)

		#expect(supportInfo.descriptionForExtendedBanMask("$q:quiet") == nil)
	}

	/// A value each token accepts, all of them different from the default. The
	/// switch has no default, so a new token needs its sample here.
	private static func sampleValue(for token: ISupportToken) -> String? {
		switch token {
		case .accountrequired, .excepts, .invex, .namesx, .silence, .uhnames, .utf8only, .whox: nil
		case .awaylen, .channellen, .chathistory, .keylen, .kicklen, .linelen, .maxtargets, .modes, .monitor,
		     .nicklen, .topiclen, .watch: "7"
		case .accountextban: "account"
		case .bot: "B"
		case .casemapping: "ascii"
		case .chanlimit, .maxlist: "b:5"
		case .chanmodes: "b,k,l,i"
		case .chantypes: "&"
		case .clienttagdeny: "*"
		case .elist: "CTU"
		case .extban: "~,a"
		case .fileHost: "https://example.net/uploads"
		case .icon: "https://example.net/icon.png"
		case .msgreftypes: "timestamp"
		case .network: "Example"
		case .prefix: "(q)~"
		case .statusmsg: "@"
		case .targmax: "PRIVMSG:4"
		}
	}

	@Test("Withdrawing a token puts back exactly what the protocol assumes", arguments: ISupportToken.allCases)
	func withdrawalRestoresTheDefaults(_ token: ISupportToken) {
		let supportInfo = SupportInfo()
		let sample = Self.sampleValue(for: token).map { "\(token.rawValue)=\($0)" } ?? token.rawValue

		supportInfo.processConfigurationData(sample)
		// These two hold no value: all they do is ask for a capability.
		if token != .namesx, token != .uhnames {
			#expect(supportInfo.table != ISupportTable())
		}

		let effects = supportInfo.processConfigurationData("-\(token.rawValue)")

		#expect(supportInfo.table == ISupportTable())
		#expect(effects.withdrawnCapabilities == token.announcedCapability)
	}

	@Test("A quiet list needs q among the list modes of CHANMODES", arguments: [
		("CHANMODES=beq,k,l,imnpst", true),
		("CHANMODES=be,k,l,imnpst", false),
		("CHANMODES=be,k,l,imnpqst", false),
		("CHANMODES=beq,k,l,imnpst PREFIX=(qov)~@+", false),
		("NETWORK=Example", false),
	])
	func quietListSupport(_ configuration: String, _ isSupported: Bool) {
		let supportInfo = supportInfoWithConfiguration(configuration)

		#expect(supportInfo.isListSupported(.quiet) == isSupported)
		#expect(supportInfo.modeSymbol(forList: .quiet) == (isSupported ? "q" : nil))
	}

	@Test("Withdrawing SILENCE clears its support")
	func withdrawingSilenceClearsSupport() {
		let supportInfo = supportInfoWithConfiguration("SILENCE=25")

		#expect(supportInfo.silenceSupported)

		supportInfo.processConfigurationData("-SILENCE")

		#expect(supportInfo.silenceSupported == false)
	}

	/// `MONITOR=5` says both that the server takes the command and how many
	/// names it will hold. Only the first half was read, so the session kept
	/// adding names the server answered with ERR_MONLISTFULL.
	@Test("MONITOR and WATCH keep the list size they advertise")
	func presenceListCeilingsAreParsed() {
		let supportInfo = supportInfoWithConfiguration("MONITOR=5 WATCH=128")

		#expect(supportInfo.maximumMonitorEntries == 5)
		#expect(supportInfo.maximumWatchEntries == 128)

		supportInfo.processConfigurationData("-MONITOR -WATCH")

		#expect(supportInfo.maximumMonitorEntries == 0)
		#expect(supportInfo.maximumWatchEntries == 0)
	}

	@Test("A re-sent MONITOR without a count forgets the earlier count")
	func resentPresenceTokenReplacesItsCount() {
		let supportInfo = supportInfoWithConfiguration("MONITOR=5")

		supportInfo.processConfigurationData("MONITOR")

		#expect(supportInfo.maximumMonitorEntries == 0)
	}

	/** `ServerSession.supportInfo` is `lazy`, so the table is built the first time
	 anything reads it — and that can be long after the session recorded the
	 capability facts `WATCH` and `MONITOR` stand in for. Construction used to
	 run the reconnect reset and call straight back into the session, so the first
	 read of the table turned `WATCH` back off: `enableCapability(.watchCommand)`
	 reads the ceiling on its way to asking about the tracked peers and undid
	 itself, and nothing was ever sent. A reset now only reports what it cleared,
	 so nothing the session did not ask for can withdraw a fact. */
	@Test("Building the table withdraws no capability the session already recorded")
	func aFreshTableWithdrawsNothing() {
		let session = TestServerSession()
		session.markAsLoggedIn()

		session.enableCapability(.watchCommand)

		#expect(session.isCapabilityEnabled(.watchCommand))
		/* The first read of the lazy table, which is what used to withdraw it. */
		#expect(session.supportInfo.maximumWatchEntries == 0)
		#expect(session.isCapabilityEnabled(.watchCommand))
	}

	/// A reconnect really has lost what the old server advertised, so the reset
	/// that follows one reports the facts those tokens stood in for and the
	/// session withdraws them.
	@Test("Resetting the table after a reconnect withdraws them")
	func aResetWithdrawsTheFacts() {
		let session = TestServerSession()
		session.markAsLoggedIn()
		session.apply(session.supportInfo.processConfigurationData("WATCH=128"))

		#expect(session.isCapabilityEnabled(.watchCommand))

		session.apply(session.supportInfo.reset())

		#expect(session.isCapabilityEnabled(.watchCommand) == false)
		#expect(session.supportInfo.maximumWatchEntries == 0)
	}

	/// The pre-CAP `PROTOCTL` spellings go out once, and the fact the session
	/// records from the first line is what stops the next one repeating them.
	@Test("NAMESX and UHNAMES write their PROTOCTL line once")
	func legacyPrefixTokensWriteTheirLineOnce() {
		let session = TestServerSession()
		session.markAsLoggedIn()

		session.apply(session.supportInfo.processConfigurationData("NAMESX UHNAMES"))
		session.apply(session.supportInfo.processConfigurationData("NAMESX UHNAMES"))

		let sentLines = (session.sentLines as NSArray).compactMap { $0 as? String }
		#expect(sentLines == ["PROTOCTL NAMESX", "PROTOCTL UHNAMES"])
		#expect(session.isCapabilityEnabled([.multiPrefix, .userhostInNames]))
	}

	/// The commas between the targets are bytes on the line too.
	@Test("A byte budget splits a target list that has no count limit")
	func aByteBudgetSplitsAnUnlimitedTargetList() {
		let targets = ["#aa", "#bb", "#cc", "#dd"]

		#expect(WireBatching.chunkTargets(targets, limit: 0, budget: 7) == [["#aa", "#bb"], ["#cc", "#dd"]])
		#expect(WireBatching.chunkTargets(targets, limit: 0, budget: 6) == targets.map { [$0] })
		#expect(WireBatching.chunkTargets(["#longer-than-the-budget"], limit: 0, budget: 4).count == 1)
	}

	@Test("Collection, flag and name tokens are read")
	func readsCollectionTokens() {
		let supportInfo = supportInfoWithConfiguration(
			"CHANTYPES=#& STATUSMSG=@+ MAXLIST=beI:100 EXTBAN=~,qjm ELIST=CTU"
				+ " CLIENTTAGDENY=*,-typing NETWORK=Example SILENCE=15 WHOX SAFELIST UTF8ONLY"
		)

		#expect(supportInfo.channelNamePrefixes == ["#", "&"])
		#expect(supportInfo.statusMessagePrefixCharacters == ["@", "+"])
		#expect(supportInfo.maximumListEntries(forModeSymbol: ChannelModeSymbol("b")) == 100)
		#expect(supportInfo.maximumListEntries(forModeSymbol: ChannelModeSymbol("q")) == 0)
		#expect(supportInfo.extendedBanPrefix == "~")
		#expect(supportInfo.extendedBanTypes == ["q", "j", "m"])
		#expect(supportInfo.extendedListSupportsToken("c"))
		#expect(supportInfo.extendedListSupportsToken("z") == false)
		#expect(supportInfo.isClientTagDenied("anything"))
		#expect(supportInfo.isClientTagDenied("typing") == false)
		#expect(supportInfo.networkName == "Example")
		#expect(supportInfo.silenceSupported)
		#expect(supportInfo.whoxSupported)
		#expect(supportInfo.utf8Only)
		#expect(supportInfo.configurationReceived)
	}

	@Test("A reset puts the defaults back")
	func resetRestoresDefaults() {
		let supportInfo = supportInfoWithConfiguration("AWAYLEN=200 PREFIX=(qaohv)~&@%+ CASEMAPPING=ascii")

		supportInfo.reset()

		#expect(supportInfo.maximumAwayLength == 0)
		#expect(supportInfo.caseMapping == .rfc1459)
		#expect(supportInfo.userPrefix(forModeSymbol: "o") == "@")
		#expect(supportInfo.userPrefix(forModeSymbol: "q") == nil)
		#expect(supportInfo.configurationReceived == false)
	}

	/** `NSString.integerValue` accepts trailing junk and saturates at `Int.max`
	 on overflow, so a `LINELEN` read that way grows past anything the splitter
	 would cut and the session stops splitting. */
	@Test("A numeric token with trailing junk or an overflow is not believed")
	func numericTokensRejectTrailingJunkAndOverflow() {
		let junk = supportInfoWithConfiguration("NICKLEN=50abc")

		#expect(junk.maximumNicknameLength == UInt(ProtocolLimits.defaultNicknameMaximumLength))

		let overflow = supportInfoWithConfiguration("LINELEN=99999999999999999999")

		#expect(overflow.maximumLineLength == 0)
	}

	/// Tokens that no server should send must not crash the parser.
	@Test("Malformed tokens leave the table usable", arguments: [
		"",
		"   ",
		"=",
		"=value",
		"-",
		"--",
		"-NOSUCHTOKEN",
		"CHANMODES=",
		"CHANMODES=,,,",
		"CHANMODES=a,b,c,d,e,f",
		"CHANLIMIT=:",
		"CHANLIMIT=#",
		"TARGMAX=PRIVMSG:",
		"MAXLIST=b:0",
		"EXTBAN=",
		"EXTBAN=,",
		"PREFIX=()x",
		"STATUSMSG=",
		"SILENCE=",
		"NETWORK=",
	])
	func toleratesMalformedTokens(configuration: String) {
		let supportInfo = supportInfoWithConfiguration(configuration)

		/* The only contract is that parsing completed and the object is usable. */
		#expect(supportInfo.casefoldString("A") == "a")
	}

	private func supportInfoWithConfiguration(_ configuration: String) -> SupportInfo {
		let supportInfo = SupportInfo()

		supportInfo.processConfigurationData(configuration)

		return supportInfo
	}
}
