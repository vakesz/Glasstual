// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Observation
import SwiftUI

/** A main-actor observable face on the typed key store, for the SwiftUI sheets.

 The keys are values rather than properties of an object, so there is nothing
 for `@Observable` to track per setting. What is tracked instead is one
 revision counter that every read touches and every defaults change bumps: a
 view that reads any setting through this store is re-evaluated when any
 setting changes. That is coarse, and right for a settings sheet, where the
 alternative — 170 published properties — buys precision nothing needs. */
@MainActor
@Observable
final class ObservableSettings {
	static let shared = ObservableSettings()

	/// Touched by every read and bumped by every change. Private because it is
	/// the mechanism, not part of the interface.
	private var revision: UInt = 0

	/// Cancels itself when it goes, which for this one is never: the store is a
	/// singleton the process holds for as long as it runs.
	@ObservationIgnored
	private let observations = NotificationSubscriptions()

	/// Makes the running application act on a setting written through this
	/// store. The application installs it once it has something to reload.
	@ObservationIgnored
	var performReload: (SettingsReloadAction) -> Void = { _ in }

	private init() {
		/* Two notifications, because each covers writes the other misses.
		 `GlasstualUserDefaults` announces its own writes; the system posts
		 `UserDefaults.didChangeNotification` for keys in the standard domain
		 and for raw writes to the container, both only from this process.

		 No `object` filter: code that runs off the main actor writes through a
		 `UserDefaults` handle of its own, and that change has to be seen too. */
		for name in [UserDefaults.didChangeNotification, .userDefaultsDidChange] {
			observations.observe(name) { [weak self] _ in
				self?.invalidate()
			}
		}
	}

	subscript<Value>(key: SettingsKey<Value>) -> Value {
		get {
			_ = revision
			return key.value
		}
		set {
			key.value = newValue
			reload(key)
		}
	}

	/// `nil` while nothing has been written — for the settings whose unset state
	/// means something, such as a colour well that follows the appearance until
	/// the user picks a colour.
	subscript<Value>(stored key: SettingsKey<Value>) -> Value? {
		get {
			_ = revision
			return key.storedValue
		}
		set {
			key.storedValue = newValue
			reload(key)
		}
	}

	/// A binding that ignores a value the key's declaration refuses, so a
	/// control cannot store what an import would reject.
	func binding<Value>(for key: SettingsKey<Value>) -> Binding<Value> {
		Binding(
			get: { self[key] },
			set: { newValue in
				guard key.accepts(newValue) else { return }
				self[key] = newValue
			}
		)
	}

	/// Restores a key to its declared default.
	func reset(_ key: some AnySettingsKey) {
		key.reset()
		reload(key)
	}

	/** Answers the write: whatever the key that was just written obliges the
	 running application to redo.

	 Derived from the key rather than stated by the control that wrote it, so a
	 pane cannot name the wrong reload. */
	private func reload(_ key: some AnySettingsKey) {
		performReload(SettingsReload.action(forKeys: [key.name]).subtracting(.wholeSessionOnly))
		/* The store drops a write that matches what is already stored, so it
		 posts nothing; a view that pushed the value still has to be told
		 that its read is stale. */
		invalidate()
	}

	/// Marks every reading view stale. Public because a few values -- the
	/// transcript folder bookmark, and everything a settings import writes --
	/// reach the store without going through this one, so nothing announces them.
	func invalidate() {
		revision &+= 1
	}
}
