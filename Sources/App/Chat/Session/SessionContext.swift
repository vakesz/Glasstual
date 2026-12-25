// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What a session collaborator may ask of the connection it serves.

 A collaborator holds its host weakly and declares what else it needs in a
 refinement of this protocol beside its own type. A member belongs here only
 when three collaborators need it. */
protocol SessionContext: AnyObject {
	var environment: ChatEnvironment { get }
	var supportInfo: ISupport { get }
	var isLoggedIn: Bool { get }
	var userNickname: String { get }

	func isCapabilityEnabled(_ capability: CapabilitySet) -> Bool
	func send(_ command: RemoteCommand, arguments: [String])
	func casefoldNickname(_ nickname: String) -> String
	func nicknameIsMyself(_ nickname: String) -> Bool
	func findConversation(_ name: String) -> Conversation?

	/// Prints into the selected conversation of the session, or its console.
	func printDebugInformation(_ message: String, asCommand command: String)
	func printDebugInformation(toConsole message: String, asCommand command: String)
	/// Prints how the command typed as `command` is written.
	func printInvalidSyntaxMessage(for command: String)
}

extension SessionContext {
	func printDebugInformation(_ message: String) {
		printDebugInformation(message, asCommand: ChatLineFormat.defaultCommand)
	}

	func printDebugInformation(toConsole message: String) {
		printDebugInformation(toConsole: message, asCommand: ChatLineFormat.defaultCommand)
	}
}

/// State that lives no longer than one connection.
protocol ConnectionScoped: AnyObject {
	/// Forgets the connection's state. Called once per teardown.
	func connectionDidReset()
	/// Stops timers and tasks, and leaves the rest of the state alone.
	func cancelScheduledWork()
}
