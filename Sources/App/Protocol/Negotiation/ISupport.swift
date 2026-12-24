// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** What one connection's server has advertised through ISUPPORT.

 The values themselves are in ``ISupportTable``, whose properties read as
 properties of this type. This type owns how they come and go: it remembers
 what each token asked for, and the table is always the defaults with every
 remembered change applied. Withdrawing a token is therefore forgetting its
 changes, and no token needs to say how it is undone. */
@dynamicMemberLookup
final class ISupport {
	var serverAddress: String?

	/// What the last usable form of each token asked for.
	private var changesByToken: [ISupportToken: [ISupportChange]] = [:]

	private(set) var table = ISupportTable()

	/** The advertised prefixes as a value, and the one copy every prefix question
	 is answered from.

	 Rebuilt with the table rather than per question: ranking a member list asks
	 for a rank per member per mode, and the members are ranked off the main
	 actor from this very value. */
	private(set) var userPrefixes = UserPrefixTable()

	/** The most recent 005 line, its values unescaped, kept so the numeric
	 handler can spell back out what the server just said.

	 Only the newest line is ever read, and a server may send 005 for as long as
	 it stays connected, so the earlier ones are not kept. */
	private var lastConfiguration: [String: ISupportValue] = [:]
	private var hasReceivedConfiguration = false

	subscript<Value>(dynamicMember keyPath: KeyPath<ISupportTable, Value>) -> Value {
		table[keyPath: keyPath]
	}

	var configurationReceived: Bool {
		hasReceivedConfiguration
	}

	var stringValueForLastUpdate: String? {
		guard lastConfiguration.isEmpty == false else {
			return nil
		}

		return stringValue(forConfiguration: lastConfiguration)
	}

	/// The network's name as the sidebar and the window title show it.
	var networkNameFormatted: String? {
		table.networkName.map { String(localized: .IRC.ircNetwork($0)) }
	}

	/** Forgets everything the server advertised, and reports the capability facts
	 the tokens stood in for. */
	@discardableResult
	func reset() -> ISupportEffects {
		var effects = ISupportEffects()

		for token in ISupportToken.allCases {
			effects.withdrawnCapabilities.formUnion(token.announcedCapability)
		}

		lastConfiguration = [:]
		hasReceivedConfiguration = false
		serverAddress = nil
		changesByToken = [:]
		rebuildTable()

		return effects
	}

	/// Tokens set separate properties, so the order they are applied in does not
	/// matter.
	private func rebuildTable() {
		var rebuilt = ISupportTable()

		for change in changesByToken.values.joined() {
			rebuilt.apply(change)
		}

		table = rebuilt
		userPrefixes = UserPrefixTable(
			modeSymbols: rebuilt.userModePrefixPairs.map(\.modeSymbol),
			prefixCharacters: rebuilt.userModePrefixPairs.map(\.character),
			caseMapping: rebuilt.caseMapping
		)
	}

	/// Whether two spellings are one setting: the same name in any case, or
	/// the bare and draft names of one token.
	private func namesSameSetting(_ first: String, _ second: String) -> Bool {
		if first.caseInsensitiveCompare(second) == .orderedSame {
			return true
		}

		guard let token = ISupportToken(tokenName: first) else { return false }

		return token == ISupportToken(tokenName: second)
	}

	/** Reads one ISUPPORT line into the table.

	 Nothing here reaches the server or the capability state: what the tokens
	 ask for beyond their values comes back as ``ISupportEffects`` for the session
	 to apply. */
	@discardableResult
	func processConfigurationData(_ configurationData: String) -> ISupportEffects {
		var effects = ISupportEffects()
		var configuration: [String: ISupportValue] = [:]

		for segment in LineParser.wireTokens(in: configurationData.trimmingCharacters(in: .whitespacesAndNewlines)) {
			let (key, value) = Self.keyAndValue(in: segment)

			if key.hasPrefix("-"), key.count > 1 {
				let withdrawnKey = String(key.dropFirst())

				withdraw(withdrawnKey, into: &effects)
				configuration = configuration.filter { namesSameSetting($0.key, withdrawnKey) == false }
			} else {
				configuration[key] = value.map(ISupportValue.text) ?? .flag

				if let token = ISupportToken(tokenName: key) {
					record(token, value: value, into: &effects)
				}
			}
		}

		rebuildTable()

		if configuration.isEmpty == false {
			lastConfiguration = configuration
			hasReceivedConfiguration = true
		}

		return effects
	}

	/// One token taken apart at its `=`. An empty value reads as no value
	/// except where the token gives emptiness a meaning of its own.
	private static func keyAndValue(in segment: String) -> (key: String, value: String?) {
		guard let equalSign = segment.firstIndex(of: "="), equalSign != segment.startIndex else {
			return (segment, nil)
		}

		let key = String(segment[..<equalSign])
		let value = ISupportTokenParser.unescapedValue(segment[segment.index(after: equalSign)...])

		if value.isEmpty, ISupportToken(tokenName: key)?.readsAnEmptyValueAsNone != true {
			return (key, nil)
		}

		return (key, value)
	}

	/// Remembers what a token asks for in place of what it asked for before. A
	/// value that cannot be read asks for nothing, and leaves the earlier one
	/// standing.
	private func record(_ token: ISupportToken, value: String?, into effects: inout ISupportEffects) {
		let changes = ISupportChange.reading(token, value: value)

		guard changes.isEmpty == false else {
			return
		}

		changesByToken[token] = changes

		for change in changes {
			switch change {
			case let .enablesCapability(capability):
				effects.enabledCapabilities.insert(capability)
			case let .legacyCapability(legacy):
				effects.legacyCapabilities.append(legacy)
			default:
				break
			}
		}
	}

	private func withdraw(_ key: String, into effects: inout ISupportEffects) {
		if let token = ISupportToken(tokenName: key) {
			changesByToken[token] = nil
			effects.withdrawnCapabilities.formUnion(token.announcedCapability)
		}

		lastConfiguration = lastConfiguration.filter { namesSameSetting($0.key, key) == false }
	}

	func parseModes(_ modeString: String) -> [ModeInfo] {
		ModeParser.parse(modeString, channelModeKinds: table.channelModeKinds)
	}
}
