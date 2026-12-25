// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

private let outboundTransportLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "OutboundTransport"
)

/// Where every command the session sends becomes one line on the wire.
extension ServerSession {
	func send(_ command: RemoteCommand, arguments: [String]) {
		sendCommand(command, arguments: arguments, tags: nil)
	}

	/// Tags enabled by another capability remain available without message-tags.
	/// Client-only tags also respect the server's CLIENTTAGDENY policy.
	func sendCommand(_ command: RemoteCommand, arguments: [String], tags: [String: String]?) {
		let negotiatedTags = tags?.filter { name, _ in
			if name == "label" {
				return labeledResponseTrackingEnabled()
			}
			return isCapabilityEnabled(.messageTags) && isClientTagPermitted(name)
		}
		do {
			let line = try SendingMessage.string(command: command, arguments: arguments, tags: negotiatedTags)
			sendLine(line)
		} catch {
			/* The arguments came from somewhere a user can type into, and the
			 line they make is not the command they meant. Nothing goes out. */
			outboundTransportLogger
				.error("Refused to send \(command.wireName, privacy: .public): \(String(describing: error), privacy: .public)")
			printDebugInformation(toConsole: String(localized: .IRC.oneOrMoreArgumentsAreNot))
		}
	}

	/** Sends a `TAGMSG` carrying `tags`, or nothing.

	 A `TAGMSG` has no body, so its tags are its whole meaning and they stand or
	 fall together: a reaction stripped of its `+draft/react` is a bare reply
	 marker. Where `CLIENTTAGDENY` refuses any of them the message is not sent at
	 all, rather than spending a line the server drops or relays half of. */
	@discardableResult
	func sendTagMessage(_ tags: [String: String], toTarget target: String) -> Bool {
		guard isCapabilityEnabled(.messageTags), tags.isEmpty == false, target.isEmpty == false,
		      tags.keys.allSatisfy(isClientTagPermitted)
		else {
			return false
		}

		sendCommand(.tagmsg, arguments: [target], tags: tags)
		return true
	}

	/// Whether the server relays the tag `name`, written as it goes on the wire.
	/// Only a client-only tag — one spelled with a leading `+` — is subject to
	/// `CLIENTTAGDENY`, which names them without it.
	func isClientTagPermitted(_ name: String) -> Bool {
		guard name.hasPrefix("+") else {
			return true
		}

		return supportInfo.isClientTagDenied(String(name.dropFirst())) == false
	}

	/** The bytes one command has left for the parameters that follow
	 `fixedArguments`.

	 The line the server accepts is `LINELEN` including its CR LF, or the RFC's
	 512 when it advertised none; the command name, the arguments already
	 decided, and the spaces between them all come out of it first. Never less
	 than one byte, so a command with impossible framing still makes progress
	 rather than looping. */
	func outboundParameterBudget(forCommand command: String, fixedArguments: [String]) -> Int {
		let maximum = ProtocolLimits.bodyLimit(forAdvertisedLineLength: Int(supportInfo.maximumLineLength))
		let overhead = fixedArguments.reduce(command.utf8.count) { $0 + 1 + $1.utf8.count } + 1

		return max(maximum - overhead, 1)
	}
}
