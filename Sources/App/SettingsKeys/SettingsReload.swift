// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

nonisolated extension Notification.Name {
	static let settingsReloadRequested = Notification.Name("Glasstual.settingsReloadRequested")
}

/** The announcement each owner of live state listens for.

 A `MainActorMessage` rather than a bare notification because the reload has to
 be finished by the time the write that asked for it returns: Foundation calls
 these observers inline on the main actor, so a settings sheet that flips a
 switch sees the member list redrawn in the same turn, and a settings import
 finishes reloading before it reports that it is done. */
nonisolated struct SettingsReloadRequest: NotificationCenter.MainActorMessage, Sendable {
	/// Nothing owns the request -- it is about the defaults store, which is a
	/// value -- so it is posted without a subject and every observer sees it.
	typealias Subject = NSApplication

	private static let actionKey = "action"

	let action: SettingsReloadAction

	static var name: Notification.Name {
		.settingsReloadRequested
	}

	static func makeMessage(_ notification: Notification) -> Self? {
		guard let rawValue = notification.userInfo?[actionKey] as? UInt else {
			return nil
		}

		return Self(action: SettingsReloadAction(rawValue: rawValue))
	}
}

/** What a changed setting makes the running application redo.

 A setting is read where it is used, so most changes need nothing. The keys
 that do say so in their declaration, and a change to anything else carries only
 `settingsChanged`.

 Nothing here reaches into a window, a list or a connection: the obligations are
 announced and each owner answers the ones that are its own. Performing them
 lives in `Application` (`SettingsReloadPerformer`), the one place that
 sequences the application-wide services -- the appearance and the transcript
 theme -- which have to have moved before anything redraws against them. */
nonisolated enum SettingsReload {
	static func action(forKeys names: [String]) -> SettingsReloadAction {
		names.reduce(into: .settingsChanged) { action, name in
			action.formUnion(SettingsKeys.key(named: name)?.reload ?? [])
		}
	}
}
