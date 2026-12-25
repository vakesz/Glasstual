// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What ``XDCCRequester`` needs of the session besides ``SessionContext``.
protocol XDCCHost: SessionContext {
	/// The session, as the file-transfer window knows it by.
	var owningSession: ServerSession { get }
	/// Tells one connect attempt of the session from the next.
	var startupIdentifier: UUID { get }

	func stringIsNickname(_ string: String) -> Bool
	func findUser(_ nickname: String) -> User?
	/// Sends a line without printing it, and keeps its echo out.
	func sendUnprinted(_ command: RemoteCommand, to target: String, text: String)
}
