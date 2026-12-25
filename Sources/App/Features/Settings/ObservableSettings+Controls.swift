// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import SwiftUI

/** The bindings a control needs that a stored value does not have: a slider
 wants a `Double`, a colour well a `Color`, and some switches read the opposite
 of what they store.

 Everything here still goes through the typed key, so no pane touches a raw
 defaults name. */
extension ObservableSettings {
	/// A checkbox whose label states the opposite of the stored key.
	func invertedBinding(for key: SettingsKey<Bool>) -> Binding<Bool> {
		Binding(
			get: { self[key] == false },
			set: { self[key] = ($0 == false) }
		)
	}

	/// A slider over a count the store keeps as a whole number.
	func sliderBinding(for key: SettingsKey<UInt>) -> Binding<Double> {
		Binding(
			get: { Double(self[key]) },
			set: { self[key] = UInt(max(0, $0.rounded())) }
		)
	}

	/// A colour well over a key that always has a colour.
	func colorBinding(for key: SettingsKey<SettingsColor>) -> Binding<Color> {
		Binding(
			get: { Color(nsColor: self[key].color) },
			set: { self[key] = SettingsColor(NSColor($0)) ?? self[key] }
		)
	}

	/// A colour well over a key whose unset state means "let the appearance
	/// decide"; the well shows clear until the user picks something.
	func storedColorBinding(for key: SettingsKey<SettingsColor>) -> Binding<Color> {
		Binding(
			get: { self[stored: key].map { Color(nsColor: $0.color) } ?? .clear },
			set: { self[stored: key] = SettingsColor(NSColor($0)) }
		)
	}
}
