// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Behaviour corpus for the channel mode string parser.
///
/// Every case is parsed against `CHANMODES=beI,k,l,imnpst` and
/// `PREFIX=(ov)@+`, the shape almost every network advertises.
@MainActor
@Suite("Channel mode parsing")
struct ModeParserTests {
	nonisolated struct ParsedMode: Sendable, Equatable {
		let symbol: String
		let isSet: Bool
		let parameter: String?

		init(_ symbol: String, _ isSet: Bool, _ parameter: String? = nil) {
			self.symbol = symbol
			self.isSet = isSet
			self.parameter = parameter
		}
	}

	nonisolated struct ModeCase: Sendable {
		let modeString: String
		let expected: [ParsedMode]

		init(_ modeString: String, _ expected: [ParsedMode]) {
			self.modeString = modeString
			self.expected = expected
		}
	}

	private static func supportInfo() -> ISupport {
		let supportInfo = ISupport()

		supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")

		return supportInfo
	}

	nonisolated static let modeCases: [ModeCase] = [
		/* Class A modes always consume a parameter. */
		ModeCase("+beI one two three", [
			ParsedMode("b", true, "one"), ParsedMode("e", true, "two"), ParsedMode("I", true, "three"),
		]),
		/* Runs of whitespace between tokens collapse. */
		ModeCase("+o    alice", [ParsedMode("o", true, "alice")]),
		/* Unknown modes are reported without consuming a parameter. */
		ModeCase("+Z leftover", [ParsedMode("Z", true, nil)]),
		ModeCase("-Z", [ParsedMode("Z", false, nil)]),
		/* Tokens that carry no sign are skipped, not treated as modes. */
		ModeCase("   ", []),
		ModeCase("alice", []),
		ModeCase("+", []),
		ModeCase("-", []),
		/* A stray parameter after a parameter-less mode is ignored. */
		ModeCase("+i leftover", [ParsedMode("i", true, nil)]),
		/* Later sign tokens reset the direction. */
		ModeCase("+n -t", [ParsedMode("n", true, nil), ParsedMode("t", false, nil)]),
		/* Unsetting a class C mode leaves the next word unconsumed. */
		ModeCase("-l leftover +t", [ParsedMode("l", false, nil), ParsedMode("t", true, nil)]),
	]

	@Test(arguments: Self.modeCases)
	func parsesModeStrings(testCase: ModeCase) {
		let parsed = Self.supportInfo().parseModes(testCase.modeString).map {
			ParsedMode($0.modeSymbol.description, $0.modeIsSet, $0.modeParameter)
		}

		#expect(parsed == testCase.expected)
	}

	// MARK: - Aggregate channel state

	/// `ChannelModeState` holds its session weakly, so the suite owns one for
	/// the lifetime of each test.
	private let session = TestServerSession()

	private func channelState(applying modeString: String) throws -> ChannelModeState {
		session.supportInfo.processConfigurationData("CHANMODES=beIq,k,l,imnpst PREFIX=(ov)@+")

		let channel = try #require(session.findConversationOrCreate("#chat"))
		let state = ChannelModeState(channel: channel)

		_ = state.updateModes(modeString)

		return state
	}

	@Test
	func aggregateStateKeepsParameterisedModes() throws {
		let state = try channelState(applying: "+ntk secret +l 5")

		#expect(state.string == "+klnt secret 5")
		#expect(state.stringWithMaskedPassword == "+klnt ****** 5")
		#expect(state.modes.modeInfo(for: "k") != nil)
		#expect(state.modes.modeInfo(for: "k")?.modeParameter == "secret")
	}

	/// List modes and prefix modes belong to their own lists, not to the
	/// aggregate channel mode state.
	@Test(arguments: ["b", "q", "o", "v"] as [ChannelModeSymbol])
	func aggregateStateRejectsListAndPrefixModes(modeSymbol: ChannelModeSymbol) throws {
		let state = try channelState(applying: "+bqov mask nick alice bob")

		#expect(state.modes.modeInfo(for: modeSymbol) == nil)
	}

	@Test
	func unsettingAModeDropsItsParameterFromTheString() throws {
		let state = try channelState(applying: "+kl secret 5")

		_ = state.updateModes("-l")

		#expect(state.string == "+k secret")
	}

	// MARK: - Compiling outgoing mode changes

	@Test("One change repeats its letter for each parameter and skips empty ones")
	func modeChangePairsItsLetterWithEachParameter() {
		#expect(
			ModeParser.modeChange(symbol: "b", isSet: true, parameters: ["one", "", "two", "three", "four"])
				== ModeChangeGroup(symbols: "+bbbb", parameters: ["one", "two", "three", "four"])
		)
		#expect(
			ModeParser.modeChange(symbol: "o", isSet: false, parameters: ["alice", "bob"])
				== ModeChangeGroup(symbols: "-oo", parameters: ["alice", "bob"])
		)
	}

	@Test("A change with no parameters is no change", arguments: [[], [""]])
	func modeChangeNeedsAParameter(_ parameters: [String]) {
		#expect(ModeParser.modeChange(symbol: "o", isSet: true, parameters: parameters) == nil)
	}

	/// The mode string and its parameters stay apart, so a mask containing a
	/// space is never cut in two.
	@Test("A parameter containing a space stays one parameter")
	func parametersWithSpacesSurviveCompilation() throws {
		let change = try #require(
			ModeParser.modeChange(symbol: "b", isSet: true, parameters: ["$r:real name", "*!*@example.org"])
		)

		#expect(change.wireArguments == ["+bb", "$r:real name", "*!*@example.org"])
	}
}
