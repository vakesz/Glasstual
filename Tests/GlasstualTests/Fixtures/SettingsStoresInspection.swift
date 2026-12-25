// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual

extension SettingsStores {
	/// Both databases in one isolated suite, for an owner of a single key.
	init(suite: UserDefaults, named name: String) {
		self.init(container: suite, containerDomain: name, standard: suite, standardDomain: name)
	}

	/// What a store actually holds, without the registration domain that
	/// `object(forKey:)` falls back to. `nil` means nothing is persisted, which
	/// is a different answer from "the registered default".
	func persistedValue(for key: some AnySettingsKey) -> PropertyListValue? {
		persistentDomain(for: key.storage)[key.name].flatMap(PropertyListValue.init(propertyList:))
	}
}

extension GlasstualUserDefaults {
	/// Registered defaults represented as property-list values.
	var registeredDefaults: [String: PropertyListValue] {
		[String: PropertyListValue](
			propertyList: volatileDomain(forName: UserDefaults.registrationDomain)
		) ?? [:]
	}
}
