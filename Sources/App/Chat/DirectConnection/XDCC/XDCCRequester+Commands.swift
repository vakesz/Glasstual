// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** `/xdcc`: requesting packs from XDCC bots by typing.

 Each subcommand builds the bot's line itself from validated pieces, so
 nothing typed after the pack number reaches the bot. */
extension XDCCRequester {
	func perform(
		_ input: CommandArguments,
		command: String,
		targetConversation: Conversation?,
		on host: any XDCCHost
	) {
		var input = input
		let subcommand = input.next().lowercased()
		let bot = input.next()
		let rest = input.rest.trimmingCharacters(in: .whitespaces)

		switch subcommand {
		case "send", "get":
			guard isBot(bot, on: host), let pack = Self.packNumber(rest) else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			ask(bot, for: .pack(pack, filename: nil))
		case "batch":
			guard isBot(bot, on: host), rest.isEmpty == false else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			requestBatch(from: bot, packs: rest, on: host)
		case "list":
			guard isBot(bot, on: host), rest.isEmpty else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			ask(bot, for: .list)
		case "info":
			guard isBot(bot, on: host), let pack = Self.packNumber(rest) else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			ask(bot, for: .info(pack))
		case "cancel":
			let target = bot.isEmpty ? targetConversation.flatMap { $0.isDirect ? $0.name : nil } ?? "" : bot
			guard isBot(target, on: host), rest.isEmpty else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			cancelAll(from: target)
		case "remove":
			let pack = rest.isEmpty ? nil : Self.packNumber(rest)
			guard isBot(bot, on: host), rest.isEmpty || pack != nil else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			leaveQueue(of: bot, pack: pack)
		case "requests":
			guard bot.isEmpty else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			printRequests(on: host)
		default:
			host.printInvalidSyntaxMessage(for: command)
		}
	}

	/// Asks for each pack a list such as `1-5,7` names, in order, one line
	/// each. The list is refused whole when it is malformed or too long.
	private func requestBatch(from bot: String, packs text: String, on host: any XDCCHost) {
		switch XDCCPackRange.expand(text, limit: XDCCRequestLedger.batchLimit) {
		case let .success(packs):
			for pack in packs {
				guard ask(bot, for: .pack(pack, filename: nil)) else { break }
			}
		case .failure(.tooMany):
			host.printDebugInformation(String(localized: .IRC.xdccBatchTooLarge(String(XDCCRequestLedger.batchLimit))))
		case .failure:
			host.printDebugInformation(String(localized: .IRC.xdccInvalidPackList(text)))
		}
	}

	private func printRequests(on host: any XDCCHost) {
		expire()
		guard requests.isEmpty == false else {
			host.printDebugInformation(String(localized: .IRC.xdccNoRequests))
			return
		}
		for request in requests {
			let status = switch request.status {
			case .sent: String(localized: .IRC.xdccStatusSent)
			case let .queued(position?): String(localized: .IRC.xdccStatusQueuedAtPosition(String(position)))
			case .queued(nil): String(localized: .IRC.xdccStatusQueued)
			case .sending: String(localized: .IRC.xdccStatusSending)
			}
			host.printDebugInformation(String(localized: .IRC.xdccRequestRow(Self.label(for: request), request.bot, status)))
		}
	}

	private func isBot(_ name: String, on host: any XDCCHost) -> Bool {
		name.isEmpty == false && host.stringIsNickname(name) && XDCCAnnouncementParser.isPlausibleBotName(name)
	}

	/// `#12` or `12`, within the range a pack number can take.
	private static func packNumber(_ text: String) -> Int? {
		let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
		guard digits.isEmpty == false, digits.allSatisfy(\.isASCIIDigit), let pack = Int(digits),
		      XDCCAnnouncementParser.packRange.contains(pack)
		else { return nil }
		return pack
	}
}
