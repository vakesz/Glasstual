// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	/// Asks the server what modes a channel is under: `MODE` with nothing after
	/// the channel name.
	func requestModes(inChannelNamed channelName: String) {
		guard isLoggedIn, channelName.isEmpty == false else { return }

		send(.mode, arguments: [channelName])
	}

	/** Sends `groups` as `MODE` commands on `channelName`.

	 The structured entry point, and the one anything that knows what it is
	 changing should call: each group arrives already separated into a mode
	 string and its parameters, and is cut here only to respect the server's
	 `MODES` and the line length. Nothing to change sends nothing — asking the
	 server for a channel's modes is ``requestModes(inChannelNamed:)``.

	 A group whose mode string is empty is dropped rather than sent: it is what
	 the mode compiler answers with for a list the server stopped advertising. */
	func sendModes(_ groups: [ModeChangeGroup], inChannelNamed channelName: String) {
		guard isLoggedIn, channelName.isEmpty == false else { return }

		let budget = outboundParameterBudget(forCommand: "MODE", fixedArguments: [channelName])

		for group in groups where group.symbols.isEmpty == false {
			for command in OutboundModeCommands.groups(
				for: group,
				maximumModes: supportInfo.maximumModeCount,
				budget: budget
			) {
				send(.mode, arguments: [channelName] + command.wireArguments)
			}
		}
	}

	/** Sends the mode changes the text `symbols` and `parameters` describe.

	 The adapter the sheets and `/mode` use: they hold mode changes as the text
	 the user typed — `"-k+l hunter2 50"`, `"+b *!*@example.org"` — so the text
	 is tokenised into groups here and handed to the structured overload. It
	 parses; it decides nothing, beyond `/mode #channel` with nothing after it
	 being a request for the channel's modes. */
	func sendModes(_ symbols: String?, withParametersString parameters: String?, inChannelNamed channelName: String) {
		let tokens = LineParser.wireTokens(in: "\(symbols ?? "") \(parameters ?? "")")

		guard tokens.isEmpty == false else {
			requestModes(inChannelNamed: channelName)
			return
		}

		/* Only a channel has a `CHANMODES` table to say which letters are owed a
		 parameter; a user mode string is split on its signs alone. */
		let targetIsChannel = stringIsChannelName(channelName)
		let groups = OutboundModeCommands.groups(inTokens: tokens) { symbol, modeIsSet in
			targetIsChannel && supportInfo.modeHasParameter(String(symbol), whenModeIsSet: modeIsSet)
		}

		sendModes(groups, inChannelNamed: channelName)
	}

	func compileListOfModeChanges(
		forModeSymbol modeSymbol: String,
		modeIsSet: Bool,
		parameterString: String
	) -> [ModeChangeGroup] {
		compileListOfModeChanges(
			forModeSymbol: modeSymbol,
			modeIsSet: modeIsSet,
			modeParameters: parameterString.components(separatedBy: .whitespaces)
		)
	}

	func compileListOfModeChanges(
		forModeSymbol modeSymbol: String,
		modeIsSet: Bool,
		modeParameters: [String]
	) -> [ModeChangeGroup] {
		ModeParser.compileModeChanges(
			symbol: modeSymbol,
			isSet: modeIsSet,
			parameters: modeParameters,
			maximumModes: supportInfo.maximumModeCount
		)
	}
}
