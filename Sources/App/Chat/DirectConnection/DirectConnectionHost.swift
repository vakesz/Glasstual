// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What ``DirectConnectionCoordinator`` needs of the session besides
/// ``SessionContext``.
protocol DirectConnectionHost: SessionContext {
	/// The session a transfer is offered through and belongs to.
	var owningSession: ServerSession { get }
	/// Names the network in the store of saved certificates.
	var uniqueIdentifier: String { get }

	func stringIsNickname(_ string: String) -> Bool
	func findUser(_ nickname: String) -> User?
	func findUserTrackingAddressBookEntry(forNickname nickname: String) -> AddressBookEntry?
	func sendCTCPQuery(_ nickname: String, command: String, text: String?)
	/// Prints a line about a file or a chat into the console.
	func printDirectConnectionLine(_ text: String)
	func notifyFileTransfer(
		_ type: UserNotificationEvent,
		nickname: String,
		filename: String,
		filesize totalFilesize: UInt64,
		requestIdentifier identifier: String
	)
	/// Refuses an answer to a question that was not typed in the message field.
	func refuseUntypedPromptAnswer()
}

/// What ``DirectChatRouter`` needs of the session besides ``SessionContext``.
protocol DirectChatHost: SessionContext {
	/// The session, as a chat's connection knows it by.
	var owningSession: ServerSession { get }
	var conversationList: [Conversation] { get }

	func findConversationOrCreate(_ name: String, as type: ConversationKind) -> Conversation?
	func sendCTCPQuery(_ nickname: String, command: String, text: String?)
	/// Runs `step` for each line of text as the outbound queue has room.
	func enqueueOutboundText(conversations: [Conversation], _ step: @escaping (ServerSession) -> Bool)
	func printDebugInformation(_ message: String, in conversation: Conversation?, asCommand command: String)
	/// Prints a line about a file or a chat into the console.
	func printDirectConnectionLine(_ text: String)
	/// Prints what `nickname` said in a direct chat.
	func printDirectChatMessage(_ text: String, by nickname: String, in conversation: Conversation, as lineType: ChatLineKind)
	/// Tells the user about a message from the peer of a direct chat.
	func notifyDirectChatMessage(_ text: String, from nickname: String, in conversation: Conversation, as lineType: ChatLineKind)
}

extension DirectChatHost {
	func printDebugInformation(_ message: String, in conversation: Conversation) {
		printDebugInformation(message, in: conversation, asCommand: ChatLineFormat.defaultCommand)
	}
}

/// What ``DCCQuestions`` needs of the session besides ``SessionContext``.
protocol DCCQuestionHost: SessionContext {
	var isTerminating: Bool { get }
	/// Tells one connect attempt of the session from the next.
	var startupIdentifier: UUID { get }
	/// Tells one connection of the session from the next. `nil` without one.
	var connectionIdentifier: String? { get }
	/// Names the network in the store of saved certificates.
	var uniqueIdentifier: String { get }
	/// What the user calls the connection.
	var name: String { get }

	func findUser(_ nickname: String) -> User?
	func promptScope(
		in conversation: Conversation?,
		boundToConnection: Bool,
		origin: PromptOrigin,
		revealsMainWindow: Bool
	) -> PromptScope
}
