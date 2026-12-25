// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

public nonisolated enum ModeParser {
	/** The channel modes RFC 1459 2.3 defines, for a server that has not said
	 which it has.

	 A server may never send `CHANMODES`, and a `MODE` or `RPL_CHANNELMODEIS`
	 can arrive before it does. Without a table every letter would read as a plain
	 flag, and `+b nick!*@*` as a ban with no mask. `e` and `I` are listed
	 because a server that supports them and advertises nothing at all still
	 parameterises them; one that advertises `CHANMODES` overrides every letter
	 it names. */
	static let rfc1459ChannelModeKinds: [ChannelModeSymbol: ChannelModeKind] = [
		"b": .list, "e": .list, "I": .list,
		"k": .setting,
		"l": .settingWhenSet,
		"i": .flag, "m": .flag, "n": .flag, "p": .flag, "s": .flag, "t": .flag,
	]

	/** `channelModeKinds` with the RFC 1459 table standing in where the server
	 has advertised no `CHANMODES` of its own.

	 The one place that decision is made. A table holding nothing but the
	 `PREFIX` modes is one no `CHANMODES` has been read into yet; once one has,
	 the server's answer stands even where it is narrower than the RFC's.
	 Anything that has to know whether a mode takes a parameter — the parser
	 here, `ISupport.modeHasParameter` — asks through this, because a
	 second copy of the rule is a second answer. */
	public static func effectiveChannelModeKinds(
		_ channelModeKinds: [ChannelModeSymbol: ChannelModeKind]
	) -> [ChannelModeSymbol: ChannelModeKind] {
		let hasAdvertisedChannelModes = channelModeKinds.values.contains { $0 != .userPrefix }

		guard hasAdvertisedChannelModes == false else {
			return channelModeKinds
		}

		return rfc1459ChannelModeKinds.merging(channelModeKinds) { _, advertised in advertised }
	}

	static func parse(
		_ modeString: String,
		channelModeKinds: [ChannelModeSymbol: ChannelModeKind]
	) -> [ModeInfo] {
		let modeKinds = effectiveChannelModeKinds(channelModeKinds)

		/* RFC 1459/2812 separate tokens on SPACE only. Splitting on the wider
		 Unicode set would cut a mode parameter that legitimately contains one. */
		let tokens = LineParser.wireTokens(in: modeString)
		var tokenIndex = 0
		var modeIsSet = false
		var modes: [ModeInfo] = []

		while tokenIndex < tokens.count {
			let token = tokens[tokenIndex]
			tokenIndex += 1

			guard token.first == "+" || token.first == "-" else {
				continue
			}

			modeIsSet = (token.first == "+")

			for character in token.dropFirst() {
				switch character {
				case "+":
					modeIsSet = true
				case "-":
					modeIsSet = false
				default:
					let symbol = ChannelModeSymbol(character)
					let policy = modeKinds[symbol]?.parameterPolicy ?? .never
					var modeParameter: String?

					if policy.requiresParameter(whenModeIsSet: modeIsSet), tokenIndex < tokens.count {
						modeParameter = tokens[tokenIndex]
						tokenIndex += 1
					}

					modes.append(
						ModeInfo(
							modeSymbol: symbol,
							modeIsSet: modeIsSet,
							modeParameter: modeParameter
						)
					)
				}
			}
		}

		return modes
	}

	/** The change that sets or clears one mode over a list of parameters, or
	 `nil` when no parameter is left to change it for.

	 Structured rather than space-joined text: a mask or a key is a parameter of
	 its own on the wire. ``OutboundModeCommands`` cuts the change into the
	 commands the server takes. */
	public static func modeChange(symbol: ChannelModeSymbol, isSet: Bool, parameters: [String]) -> ModeChangeGroup? {
		let parameters = parameters.filter { $0.isEmpty == false }

		guard parameters.isEmpty == false else {
			return nil
		}

		return ModeChangeGroup(
			symbols: (isSet ? "+" : "-") + String(repeating: symbol.character, count: parameters.count),
			parameters: parameters
		)
	}
}
