// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What a Server Properties window saves through and asks its questions with.
@MainActor
struct ServerPropertiesDependencies {
	let prompts: PromptRouter
	/// Where the passwords in the edits are written.
	let credentials: KeychainPersistence
	/// The saves quitting waits for.
	let saves: ServerConfigSaveQueue
	/// The certificates and cipher suites the person agreed to, by server.
	let approvals: ServerApprovalStore
}
