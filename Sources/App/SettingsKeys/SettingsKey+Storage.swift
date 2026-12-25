// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// Shorthands over the main actor's ``SettingsStores/live``.
@MainActor
extension SettingsKey {
	/// The effective value: what the user chose, or the declared default.
	var value: Value {
		get { SettingsStores.live[self] }
		nonmutating set { SettingsStores.live[self] = newValue }
	}

	/// The stored value, or `nil` when nothing has been written and no default
	/// was registered.
	var storedValue: Value? {
		get { SettingsStores.live[stored: self] }
		nonmutating set { SettingsStores.live[stored: self] = newValue }
	}
}

/// Shorthands for code off the main actor. Each call opens a new handle, so
/// repeated reads keep one local ``SettingsStores/detached()``.
nonisolated extension SettingsKey {
	var detachedValue: Value {
		get { SettingsStores.detached()[self] }
		nonmutating set { SettingsStores.detached()[self] = newValue }
	}

	/// The persisted or registered value, without the declaration's default.
	var detachedStoredValue: Value? {
		get { SettingsStores.detached()[stored: self] }
		nonmutating set { SettingsStores.detached()[stored: self] = newValue }
	}
}

@MainActor
extension AnySettingsKey {
	/// The property-list value defined by the key's owning subsystem.
	var propertyListValue: PropertyListValue? {
		get { SettingsStores.live.propertyListValue(for: self) }
		nonmutating set { SettingsStores.live.set(newValue, for: self) }
	}

	func reset() {
		SettingsStores.live.set(nil, for: self)
	}
}

nonisolated extension UntypedSettingsKey {
	var detachedPropertyListValue: PropertyListValue? {
		get { SettingsStores.detached().propertyListValue(for: self) }
		nonmutating set { SettingsStores.detached().set(newValue, for: self) }
	}
}
