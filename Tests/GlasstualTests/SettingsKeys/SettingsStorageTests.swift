// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Settings storage", .serialized)
struct SettingsStorageTests {
	@Test("A scalar write announces the key it changed")
	func scalarWritePostsPreferenceNotification() async {
		let defaults = GlasstualUserDefaults.container
		let key = "Tests -> Preference Storage -> \(UUID().uuidString)"
		let center = NotificationCenter.default
		defer { defaults.removeObject(forKey: key) }

		await confirmation("The preference change notification is posted") { changed in
			let token = center.addObserver(
				forName: .userDefaultsDidChange,
				object: defaults,
				queue: nil
			) { notification in
				#expect(notification.userInfo?[SettingsChangeNotification.changedKeyUserInfoKey] as? String == key)
				changed()
			}
			defer { center.removeObserver(token) }

			defaults.set(42, forKey: key)
		}

		#expect(defaults.integer(forKey: key) == 42)
	}
}
