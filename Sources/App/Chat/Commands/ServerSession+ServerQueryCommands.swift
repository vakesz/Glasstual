// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchNativeRequestCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		let arguments = parsed.arguments.rest
		switch command {
		case .ison:
			guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command) else { return }
			createHiddenCommandResponses()
			/* One nickname per parameter, and split over as many commands as the
			 list needs. `sendIson` opens a request for each of them. */
			presence.sendIson(forNicknames: LineParser.wireTokens(in: arguments), hideResponse: false)

		case .names:
			guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command) else { return }
			createHiddenCommandResponses()
			/* `NAMES #one #two` asks about two channels. Sent as one parameter it
			 asked about a channel whose name has a space in it. */
			send(.names, arguments: LineParser.wireTokens(in: arguments))

		case .recv:
			guard requireArguments(parsed.arguments, for: parsed.command), socket != nil else { return }
			connectionDidReceive(arguments)

		case .redact:
			guard isLoggedIn else { return }
			guard isCapabilityEnabled(.messageRedaction) else {
				printDebugInformation(String(localized: .IRC.redactionUnsupported))
				return
			}
			guard let conversation = output?.selectedConversation(on: self) else { return }
			/* With no identifier the command deletes the newest message the
			 person sent that the transcript still holds. */
			if parsed.arguments.isEmpty {
				guard let identifier = conversation.presentation?.newestMessageIdentifier(
					sentBy: { [self] in nicknameIsMyself($0) }
				) else {
					printInvalidSyntaxMessage(for: parsed.command)
					return
				}
				redactMessage(withIdentifier: identifier, in: conversation, reason: nil)
				return
			}
			var tokens = parsed.arguments
			let identifier = tokens.next()
			let reason = tokens.rest
			redactMessage(withIdentifier: identifier, in: conversation, reason: reason.isEmpty ? nil : reason)

		case .setname:
			guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command) else { return }
			guard isCapabilityEnabled(.setName) else {
				printDebugInformation(String(localized: .IRC.thisServerDoesNotSupportChanging))
				return
			}
			send(.setname, arguments: [arguments])

		default:
			assertHandled(command)
		}
	}

	func dispatchNativeCapabilityCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		let arguments = parsed.arguments.rest
		switch command {
		case .chathistory:
			chatHistory.perform(parsed, targetConversation: targetConversation)

		case .umode:
			guard isLoggedIn else { return }
			/* `/umode +s +cfk` is two mode strings, and each is its own wire
			 parameter; joined into one the server read `+s +cfk` as a single
			 mode string and set nothing after the space. */
			sendModes(arguments, withParametersString: nil, inChannelNamed: userNickname)

		case .monitor, .watch:
			guard isLoggedIn, let wireCommand = command.relayedRemoteCommand,
			      requireArguments(parsed.arguments, for: parsed.command) else { return }
			let components = LineParser.wireTokens(in: arguments)
			if components.contains(where: { $0.hasPrefix("-") || $0.hasPrefix("+") }) {
				printDebugInformation(String(localized: .IRC.pleaseUseTheAddressBook))
				return
			}
			if components.contains(where: { $0.caseInsensitiveCompare("c") == .orderedSame }) == false {
				createHiddenCommandResponses()
			}
			/* One parameter per token, the way the command index describes the
			 command. */
			send(wireCommand, arguments: components)

		case .accept:
			guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command) else { return }
			callerID.perform(arguments)

		case .silence:
			guard isLoggedIn else { return }
			guard supportInfo.silenceSupported else {
				printDebugInformation(String(localized: .IRC.thisServerDoesNotAdvertiseSupport))
				return
			}
			send(.silence, arguments: LineParser.wireTokens(in: arguments))

		default:
			assertHandled(command)
		}
	}
}
