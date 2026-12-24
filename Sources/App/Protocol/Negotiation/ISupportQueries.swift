// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The questions the rest of the session asks the ISUPPORT table.

 Every answer here is a pure function of what a 005 line already stored, so
 nothing in this file writes to the table, to the wire or to the capability
 state. ``ISupport`` itself reads and withdraws tokens. */
extension ISupport {
	func channelLimit(forChannelNamed channel: String) -> UInt {
		guard let prefix = channel.first else {
			return 0
		}

		return table.channelLimits[prefix] ?? 0
	}

	/// What the server said about how many targets `command` takes: `TARGMAX`
	/// for the command, or else `MAXTARGETS`. Zero is "no limit", and `nil` is
	/// a server that said nothing.
	private func advertisedTargetLimit(forCommand command: String) -> UInt? {
		table.maximumTargetsByCommand[command.uppercased()] ?? table.maximumTargets
	}

	/** How many targets `command` takes on one line, or zero when no count limit
	 is known.

	 Zero covers both a server that said there is no limit and one that said
	 nothing. ``groupsMultipleTargets(forCommand:)`` tells the two apart. */
	func maximumTargets(forCommand command: String) -> UInt {
		advertisedTargetLimit(forCommand: command) ?? 0
	}

	/** Whether several targets may ride on one `command`.

	 A comma-separated target list needs the server's word for it: a limit above
	 one, or an entry with an empty limit (`TARGMAX=PRIVMSG:`), which says there
	 is none. A server that advertised nothing gets one target per line, the same
	 as one that said `TARGMAX=PRIVMSG:1`: a server that does not take a list
	 answers `ERR_TOOMANYTARGETS` or silently drops every target after the
	 first, and the user has no way to tell that the message never arrived. One
	 line per target always arrives, and costs only lines.

	 `JOIN` does not come through here. A comma-separated channel list is core
	 `JOIN` syntax rather than an extension, so ``JoinBatching`` fills a line
	 whether or not the server advertised a `TARGMAX` for it.
	 */
	func groupsMultipleTargets(forCommand command: String) -> Bool {
		guard let limit = advertisedTargetLimit(forCommand: command) else {
			return false
		}

		return limit != 1
	}

	func maximumListEntries(forModeSymbol modeSymbol: ChannelModeSymbol) -> UInt {
		table.maximumListEntries[modeSymbol.character] ?? 0
	}

	func extendedListSupportsToken(_ token: String) -> Bool {
		table.extendedListTokens.contains(token.uppercased())
	}

	/** Whether `CLIENTTAGDENY` refuses this client tag.

	 Entries are read in order: `*` denies everything advertised after it and a
	 `-name` entry takes one tag back out of a blanket denial. */
	func isClientTagDenied(_ tagName: String) -> Bool {
		var denied = false

		for entry in table.clientTagDenyList {
			if entry == "*" {
				denied = true
			} else if entry.hasPrefix("-") {
				if entry.dropFirst() == tagName {
					return false
				}
			} else if entry == tagName {
				denied = true
			}
		}

		return denied
	}

	/// Whether the server said it takes extended bans at all, by the `EXTBAN`
	/// token's prefix or its letters.
	private var advertisesExtendedBans: Bool {
		table.extendedBanPrefix != nil || table.extendedBanTypes.isEmpty == false
	}

	func descriptionForExtendedBanMask(_ mask: String) -> String? {
		guard advertisesExtendedBans else {
			return nil
		}

		var body = mask

		if let prefix = table.extendedBanPrefix {
			if mask.hasPrefix(prefix) == false {
				return nil
			}

			body = String(mask.dropFirst(prefix.count))
		}

		var negated = false

		if table.extendedBanPrefix != "~", body.hasPrefix("~"), body.count > 1 {
			negated = true
			body = String(body.dropFirst())
		}

		if body.isEmpty {
			return nil
		}

		let description: String

		if let account = accountName(inExtendedBanBody: body) {
			description = ExtendedBanKind.describing(type: ExtendedBanKind.account.rawValue, argument: account)
		} else {
			let type = String(body.prefix(1))

			if table.extendedBanTypes.contains(type) == false {
				return nil
			}

			var argument: String?

			if body.count > 2, body[body.index(body.startIndex, offsetBy: 1)] == ":" {
				argument = String(body.dropFirst(2))
			} else if body.count > 1 || table.extendedBanPrefix == nil {
				return nil
			}

			description = ExtendedBanKind.describing(type: type, argument: argument)
		}

		if negated {
			return String(localized: .IRC.everyoneExcept(description))
		}

		return description
	}

	/// The account an extended ban body names, when it is written with one of
	/// the names `ACCOUNTEXTBAN` announced.
	private func accountName(inExtendedBanBody body: String) -> String? {
		for name in table.accountExtendedBanNames where body.hasPrefix(name + ":") {
			let account = String(body.dropFirst(name.count + 1))

			return account.isEmpty ? nil : account
		}

		return nil
	}

	/** The extended ban that bans `account`, or `nil` when the server has no
	 account ban to offer or `account` cannot be written into one.

	 The name is the first `ACCOUNTEXTBAN` lists. A server that does not send
	 the token is asked in the conventional spelling, letter `a`, if its
	 `EXTBAN` letters include it. */
	func accountExtendedBanMask(for account: String) -> String? {
		guard advertisesExtendedBans, account.isEmpty == false,
		      account.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
		      account.contains(",") == false
		else {
			return nil
		}

		let name = table.accountExtendedBanNames.first
			?? (table.extendedBanTypes.contains(ExtendedBanKind.account.rawValue) ? ExtendedBanKind.account.rawValue : nil)

		return name.map { "\(table.extendedBanPrefix ?? "")\($0):\(account)" }
	}

	func stringValue(forConfiguration configuration: [String: ISupportValue]) -> String? {
		if configuration.isEmpty {
			return nil
		}

		var stringValue = ""

		for key in configuration.keys.sorted() {
			switch configuration[key] {
			case let .text(value):
				stringValue.append("\u{02}\(key)\u{02}=\(value) ")
			case .flag, nil:
				stringValue.append("\u{02}\(key) \u{02}")
			}
		}

		return stringValue
	}

	func casefoldString(_ string: String) -> String {
		userPrefixes.casefold(string)
	}

	/// Whether a mode letter carries a parameter.
	///
	/// Through the same RFC 1459 fallback ``ModeParser/parse(_:channelModeKinds:)``
	/// applies, so that a `MODE` arriving before 005 is answered the same way
	/// whether it is being parsed or being asked about.
	func modeHasParameter(_ modeSymbol: String, whenModeIsSet: Bool) -> Bool {
		guard let symbol = modeSymbol.first, modeSymbol.count == 1 else {
			return false
		}

		let modeKinds = ModeParser.effectiveChannelModeKinds(table.channelModeKinds)
		let policy = modeKinds[symbol]?.parameterPolicy ?? .never

		return policy.requiresParameter(whenModeIsSet: whenModeIsSet)
	}

	func userPrefix(forModeSymbol modeSymbol: String) -> String? {
		userPrefixes.userPrefix(forModeSymbol: modeSymbol)
	}

	func modeSymbolIsUserPrefix(_ modeSymbol: String) -> Bool {
		userPrefix(forModeSymbol: modeSymbol) != nil
	}

	func modeSymbol(forUserPrefix character: String) -> String? {
		table.userModePrefixPairs.first { $0.character == character }?.modeSymbol
	}

	func rankForUserPrefix(withMode modeSymbol: String) -> UInt {
		userPrefixes.rank(forModeSymbol: modeSymbol)
	}

	func isListSupported(_ listKind: ISupportListKind) -> Bool {
		modeSymbol(forList: listKind) != nil
	}

	/// The mode letter that edits a list, or `nil` when the server has no such
	/// list. No token announces quiets, and `q` is a member prefix on some
	/// servers and a flag on others, so it counts only where `CHANMODES` puts it
	/// among the list modes.
	func modeSymbol(forList listKind: ISupportListKind) -> String? {
		switch listKind {
		case .ban: "b"
		case .banException: table.banExceptionModeSymbol
		case .inviteException: table.inviteExceptionModeSymbol
		case .quiet: table.channelModeKinds["q"] == .list ? "q" : nil
		}
	}

	func statusMessagePrefix(forModeSymbol modeSymbol: String) -> String? {
		guard let character = userPrefix(forModeSymbol: modeSymbol) else {
			return nil
		}

		if table.statusMessagePrefixCharacters.contains(character) == false {
			return nil
		}

		return character
	}

	/// The `STATUSMSG` prefix a target name carries, if the character after it
	/// really does begin a channel name. The target may equally be a nickname,
	/// which never carries one.
	func extractStatusMessagePrefix(fromTargetNamed target: String) -> String {
		if target.count < 2 {
			return ""
		}

		for character in table.statusMessagePrefixCharacters where target.hasPrefix(character) {
			let nextCharacter = String(target.dropFirst().prefix(1))

			if table.channelNamePrefixes.contains(nextCharacter) {
				return character
			}
		}

		return ""
	}
}
