// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The two defaults databases a settings operation reads and writes: the
 application-group container and the application's own domain.

 The standard store is an explicit dependency, including in tests. No suite
 override changes process-global `UserDefaults.standard` or the user's
 registration domain. */
nonisolated struct SettingsStores {
	let container: UserDefaults
	let containerDomain: String
	let standard: UserDefaults
	let standardDomain: String

	private static let applicationDomain = Bundle.main.bundleIdentifier ?? ApplicationInfo.applicationBundleIdentifier()

	/// The main actor's handles, kept because settings are read on hot paths.
	@MainActor static let live = Self(container: GlasstualUserDefaults.container)

	/// Handles for the caller's own isolation domain. Making them costs more than
	/// a read, so a loop keeps one.
	static func detached() -> Self {
		Self(container: GlasstualUserDefaults.suite())
	}

	private init(container: GlasstualUserDefaults) {
		self.init(
			container: container, containerDomain: container.suiteName,
			standard: .standard, standardDomain: Self.applicationDomain
		)
	}

	init(container: UserDefaults, containerDomain: String, standard: UserDefaults, standardDomain: String) {
		self.container = container
		self.containerDomain = containerDomain
		self.standard = standard
		self.standardDomain = standardDomain
	}

	func store(for key: some AnySettingsKey) -> UserDefaults {
		key.storage == .standard ? standard : container
	}

	/** Everything a domain has persisted, read from the current-user, any-host
	 source a suite writes to. */
	func persistentDomain(for storage: SettingStorage) -> [String: Any] {
		let domain = (storage == .standard ? standardDomain : containerDomain) as CFString
		guard let names = CFPreferencesCopyKeyList(
			domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
		) as? [String] else { return [:] }
		var values: [String: Any] = [:]
		values.reserveCapacity(names.count)
		for name in names {
			if let value = CFPreferencesCopyValue(
				name as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
			) {
				values[name] = value
			}
		}
		return values
	}

	/// The effective value: what the user chose, or the declared default.
	subscript<Value>(key: SettingsKey<Value>) -> Value {
		get { self[stored: key] ?? key.defaultValue }
		nonmutating set { self[stored: key] = newValue }
	}

	/** The persisted or registered value, without the declaration's default.

	 Writing `nil` removes the value. One that has no storable form leaves the
	 existing value alone. */
	subscript<Value>(stored key: SettingsKey<Value>) -> Value? {
		get { store(for: key).object(forKey: key.name).flatMap(Value.settingValue(from:)) }
		nonmutating set {
			guard let newValue else {
				store(for: key).removeObject(forKey: key.name)
				return
			}
			guard let object = newValue.settingObject else { return }
			store(for: key).set(object, forKey: key.name)
		}
	}

	/// The value as a property list, for a key whose owner defines its structure.
	func propertyListValue(for key: some AnySettingsKey) -> PropertyListValue? {
		store(for: key).object(forKey: key.name).flatMap(PropertyListValue.init(propertyList:))
	}

	/// Writes the default into the registration domain rather than the
	/// persistent one, for a default that is made at launch.
	func registerDefault<Value>(_ value: Value, for key: SettingsKey<Value>) {
		guard let object = value.settingObject else { return }
		store(for: key).register(defaults: [key.name: object])
	}

	func set(_ value: PropertyListValue?, for key: some AnySettingsKey) {
		let store = store(for: key)
		if let value {
			store.set(value.propertyListObject, forKey: key.name)
		} else {
			store.removeObject(forKey: key.name)
		}
	}
}
