// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the main window is built with.

 The window takes the live objects it draws from and acts through; it hands each
 of its columns only the one that column uses. */
@MainActor
struct MainWindowDependencies {
	/// The connections the window draws.
	let chatSession: ChatSession
	/// The native menu commands the sidebar, the lists and the toolbar run.
	let menuController: MenuActionController
	/// The questions waiting in the conversations of the window.
	let promptRegistry: PendingPromptRegistry
	/// The appearance the application resolved, which the window adopts.
	let appearance: Appearance
	/// The installed scripts, whose names the message field completes.
	let scripts: ScriptCatalogStore
	/// The file that keeps unsent messages for the next launch.
	let drafts: DraftStore
	/// The files on their way to a server's file host.
	let uploads: FileUploads
	/// The settings import or export in progress, shared with Settings.
	let settingsTransfer: SettingsTransferSession
	/// The icons networks advertise, drawn on the sidebar's server rows.
	let networkIcons: RemoteImageStore
	/// What every transcript of the window draws with. The member list and the
	/// columns use the same theme and pictures.
	let transcript: TranscriptDependencies
	/// Whether the application has finished launching or is on its way out.
	weak var applicationState: (any ApplicationStatePresenting)?
}
