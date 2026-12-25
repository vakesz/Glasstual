// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What ``ChatHistoryRequests`` needs of the session besides ``SessionContext``.
protocol ChatHistoryRequestHost: SessionContext {
	var isTerminating: Bool { get }
	/// Tells one connection of the session from the next. `nil` without one.
	var connectionIdentifier: String? { get }
	var conversationList: [Conversation] { get }

	/// Whether an answer carries the label of the command it is for.
	func labeledResponseTrackingEnabled() -> Bool
	func sendCommand(_ command: RemoteCommand, arguments: [String], tags: [String: String]?)
}

/// What ``ChatHistoryCoordinator`` needs of the session besides
/// ``SessionContext`` and what its requests need.
protocol ChatHistoryHost: SessionContext {
	/// The newest message seen on this server, on any connection, in seconds
	/// since 1970. Zero before the first.
	var newestSeenServerTime: TimeInterval { get }
	/// Whether the session is one network of a bouncer.
	var isBouncerNetwork: Bool { get }
	var batchMessages: MessageBatchContainer { get }
	var conversationList: [Conversation] { get }

	/// The batch of `kind` that `message` arrived in, however deep.
	func batchMessage(ofKind kind: BatchKind, containing message: Message) -> MessageBatch?
	/// The open conversation `message` belongs in.
	func conversation(forTargetedMessage message: Message) -> Conversation?
	/// Hands a message of a page to the inbound state machine.
	func processIncomingMessage(_ message: Message)
	func findAddressBookEntry(forHostmask hostmask: String) -> AddressBookEntry?
	func printDebugInformation(_ message: String, in conversation: Conversation?, asCommand command: String)
}
