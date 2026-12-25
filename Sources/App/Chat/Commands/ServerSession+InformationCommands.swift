// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// When this project's first commit landed, as a Unix timestamp. `/tage` is
/// the only thing that asks, and it asks for the interval since.
private let firstCommitTimestamp: TimeInterval = 1_279_871_580

extension ServerSession {
	func dispatchNativeInformationCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		var arguments = parsed.arguments
		switch command {
		case .who:
			guard isLoggedIn, requireArguments(arguments, for: parsed.command) else { return }
			let components = LineParser.wireTokens(in: arguments.rest)
			guard let target = components.first else { return }
			createHiddenCommandResponses()
			presence.requests.recordWhoRequestOpenedAsVisible(for: supportInfo.casefoldString(target))
			/* `WHO #chan o` is a target and a flag. Joined into one parameter the
			 server matched a mask with a space in it and answered nothing. */
			send(.who, arguments: components)

		case .whois:
			guard isLoggedIn else { return }
			var firstNickname = arguments.next()
			if firstNickname.isEmpty, let targetConversation, targetConversation.isDirect {
				firstNickname = targetConversation.name
			}
			guard requireArguments(firstNickname, for: parsed.command) else { return }
			let secondNickname = arguments.next()
			send(.whois, arguments: [firstNickname, secondNickname.isEmpty ? firstNickname : secondNickname])

		case .weights:
			printNicknameWeights(in: targetConversation)

		case .myversion:
			printApplicationVersion(to: targetConversation)

		case .lagcheck, .mylag:
			printLagCheck(command)

		case .tage:
			let elapsed = Date().timeIntervalSince1970 - firstCommitTimestamp
			let readableElapsed = DateFormatting.humanReadable(elapsed, shortValue: false)
			let message = String(localized: .IRC.timeSinceFirstCommit(readableElapsed))
			if let targetConversation {
				sendPrivmsg(message, to: targetConversation)
			} else {
				printDebugInformation(toConsole: message)
			}

		default:
			assertHandled(command)
		}
	}

	/// `/lagcheck` times the round trip; `/mylag` also reports it into the
	/// conversation the user is looking at.
	private func printLagCheck(_ command: LocalCommand) {
		guard isLoggedIn, let socket else { return }
		var fields = [
			(key: "connection", value: socket.uniqueIdentifier),
			(key: "time", value: String(Date().timeIntervalSince1970)),
		]
		if command == .mylag,
		   let conversation = output?.selectedConversation(on: self)
		{
			// "channel" is the field name the lag-check CTCP payload carries.
			fields.append((key: "channel", value: conversation.name))
		}
		let payload = CTCPPolicy.formEncoded(fields)
		sendCTCPQuery(userNickname, command: .lagCheck, text: payload)
		printDebugInformation(String(localized: .IRC.waitingForResponseFromLagCheck))
	}

	// MARK: - Reports

	func printNicknameWeights(in targetConversation: Conversation?) {
		guard let targetConversation, targetConversation.isChannel else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
			return
		}
		printDebugInformation(String(localized: .IRC.nicknameCompletionWeights(targetConversation.name)))
		var hasWeights = false
		for member in targetConversation.memberList {
			let incomingWeight = member.incomingWeight
			let outgoingWeight = member.outgoingWeight
			let combinedWeight = incomingWeight + outgoingWeight
			guard combinedWeight > 0 else { continue }
			hasWeights = true
			printDebugInformation(
				String(localized: .IRC.sentReceiveTotal(
					member.user.nickname,
					Float(outgoingWeight),
					Float(incomingWeight),
					Float(combinedWeight)
				))
			)
		}
		if hasWeights == false {
			printDebugInformation(String(localized: .IRC.noWeights))
		}
	}

	func printApplicationVersion(to targetConversation: Conversation?) {
		let buildType = String(localized: .IRC.asClassicBinaryOnAnMac(String(localized: .IRC.appleSilicon)))
		var message = String(localized: .IRC.myversionCommandBuild(
			ApplicationInfo.applicationName(),
			ApplicationInfo.applicationVersionShort(),
			ApplicationInfo.applicationVersion(),
			"",
			buildType
		))
		if let targetConversation {
			message = String(localized: .IRC.iAmUsing(message))
			sendPrivmsg(message, to: targetConversation)
		} else {
			printDebugInformation(toConsole: message)
		}
	}
}
