// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What a transcript draws with and reports to, shared by every transcript the
 window makes.

 The commands a transcript raises are not here: they are the window's, and
 reach a controller as its ``TranscriptCommandSink``. */
@MainActor
struct TranscriptDependencies {
	/// The theme every row resolves its colours and fonts against.
	let theme: ThemeStore
	/// What a line is rendered against; one copy shared by every transcript.
	let settings: TranscriptSettingsStore
	let inlineImageLoader: InlineImageLoader
	/// The compiled highlight keywords every transcript renders with.
	let highlightExpressions: TranscriptHighlightExpressions
	let scrollback: Scrollback
	/// The profile pictures drawn in sender headers.
	let avatars: RemoteImageStore
	/// Where the questions a transcript command raises are asked.
	let prompts: any PromptPresenting
	/// Whether the application is on its way out, when nothing new is rendered.
	weak var applicationState: (any ApplicationStatePresenting)?
}
