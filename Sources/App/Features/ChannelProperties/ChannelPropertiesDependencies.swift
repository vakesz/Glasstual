// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What the channel editor saves through and asks its questions with.
@MainActor
struct ChannelPropertiesDependencies {
	let prompts: PromptRouter
	/// Where the channel key is written.
	let credentials: KeychainPersistence
	/// The saves quitting waits for.
	let saves: ServerConfigSaveQueue
}
