// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// One message this session sends, as the transcript shows it and as its tags
/// describe it on the wire.
struct OutgoingLine {
	/// The text to show, with a service's credentials already masked.
	let text: String
	/// Where the line is shown.
	let conversation: Conversation
	let policy: OutboundMessageOptions
	/// The command the person typed, when it is not the one on the wire.
	var localCommand: String?
	/// The message this one answers.
	var replyIdentifier: String?
	/// The channel a private message belongs to.
	var channelContext: String?
	/// The recipient of a private message shown in a channel.
	var privatePeer: String?
	/// The `@#channel` form of the target, for a message only some members receive.
	var statusTarget: String?
}

extension ServerSession {
	/** Shows `line` if it is to be shown now, and returns the tags to send it with.

	 With `echo-message` the server sends the message back and the inbound path
	 prints it, so printing here too would show it twice, unless a label lets
	 the echo be matched to the line printed now. A line that finds every label
	 taken goes out without one, and its echo prints instead. */
	func printOutgoing(_ line: OutgoingLine) -> [String: String] {
		var tags: [String: String] = [:]
		if let replyIdentifier = line.replyIdentifier {
			tags.merge(ReplyTag.tags(for: replyIdentifier)) { current, _ in current }
		}
		if let channelContext = line.channelContext {
			tags.merge(ChannelContextTag.tags(for: channelContext)) { current, _ in current }
		}

		let label = registerPendingDelivery(for: line.conversation)
		guard label != nil || isCapabilityEnabled(.echoMessage) == false else { return tags }
		tags["label"] = label

		print(
			line.text,
			by: userNickname,
			in: line.conversation,
			as: line.policy.lineType,
			command: line.localCommand ?? line.policy.remoteCommand.wireName,
			deliveryLabel: label,
			statusMessageTarget: line.statusTarget,
			channelContext: line.channelContext,
			privatePeer: line.privatePeer,
			replyIdentifier: line.replyIdentifier
		)

		return tags
	}
}
