// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The sidebar's rows, what each one is called and stored as, and how the
/// window moves between them.
@MainActor
@Suite("Settings destinations", .serialized)
struct SettingsDestinationTests {
	/// A pane no row draws is a pane nothing can reach, and a pane two rows
	/// draw is a setting shown in two places.
	@Test("Every catalogued pane is drawn by exactly one sidebar row")
	func everyPaneBelongsToOneRow() {
		var seen: [SettingsPane: Int] = [:]
		for destination in SettingsDestination.builtIn {
			for pane in destination.panes {
				seen[pane, default: 0] += 1
			}
		}
		for pane in SettingsPane.allCases {
			#expect(seen[pane] == 1, "\(pane.rawValue) is drawn by \(seen[pane] ?? 0) rows")
		}
	}

	@Test("Every sidebar row has a title, a symbol and something to draw")
	func rowsAreComplete() {
		for destination in SettingsDestination.builtIn {
			#expect(destination.title.isEmpty == false)
			#expect(destination.symbolName.isEmpty == false)
			#expect(
				destination.panes.isEmpty == false,
				"\(destination.storedIdentifier) shows nothing"
			)
		}
	}

	/// The sidebar is one level deep, so a title appearing twice would give the
	/// user two rows that read the same.
	@Test("No two sidebar rows share a title, an identity or a stored name")
	func rowsAreDistinct() {
		let destinations = SettingsDestination.builtIn
		#expect(Set(destinations.map(\.title)).count == destinations.count)
		#expect(Set(destinations.map(\.id)).count == destinations.count)
		#expect(Set(destinations.map(\.storedIdentifier)).count == destinations.count)
	}

	/// Every pane gathered with a neighbour wears its own heading, so a row
	/// that draws two of them says which settings are which.
	@Test("Every pane has a heading of its own")
	func panesHaveTitles() {
		for pane in SettingsPane.allCases {
			#expect(String(localized: pane.title).isEmpty == false, "\(pane.rawValue) has no heading")
		}
	}

	/// What the window stores has to name the same row when it is read back.
	@Test("A stored row identifier round-trips")
	func storedIdentifiersRoundTrip() {
		for destination in SettingsDestination.builtIn {
			#expect(SettingsDestination.named(destination.storedIdentifier) == destination)
		}
	}

	@Test("An identifier nothing answers to names no row", arguments: ["not-a-pane", "hidden", ""])
	func unknownIdentifiersAreRejected(_ identifier: String) {
		#expect(SettingsDestination.named(identifier) == nil)
	}

	/// Selecting a row publishes it as the pane the window reopens on, which is
	/// the production path a caller sees rather than a test-only callback.
	@Test("Every sidebar row is a destination the model accepts, and each one is remembered")
	func everyRowIsSelectable() {
		let rememberedSelection = SettingsKeys.Internals.selectedSettingsPane.value
		defer { SettingsKeys.Internals.selectedSettingsPane.value = rememberedSelection }
		let model = SettingsModel(themeStore: AppServices.theme, fileTransfers: AppServices.fileTransfers)
		model.destinations = SettingsDestination.builtIn

		for destination in model.destinations where destination.id != model.selection {
			#expect(model.select(destination.id))
			#expect(model.selection == destination.id)
			#expect(SettingsKeys.Internals.selectedSettingsPane.value == destination.storedIdentifier)
		}
	}

	/** A row is named by its first pane, so the panes it gathers alongside that
	 one have to land on it too: that is how a menu asking for the advanced
	 settings reaches a row. */
	@Test("A pane a row gathers selects the row that draws it")
	func gatheredPaneSelectsItsRow() {
		let rememberedSelection = SettingsKeys.Internals.selectedSettingsPane.value
		defer { SettingsKeys.Internals.selectedSettingsPane.value = rememberedSelection }
		let model = SettingsModel(themeStore: AppServices.theme, fileTransfers: AppServices.fileTransfers)
		model.destinations = SettingsDestination.builtIn

		#expect(model.select(.advanced))
		#expect(model.selection == .logLocation)
		#expect(SettingsKeys.Internals.selectedSettingsPane.value == "advanced")
		// The row it already shows is not a second change.
		#expect(model.select(.logLocation) == false)
		#expect(model.select(.defaultIRCopMessages))
		#expect(model.selection == .defaultIdentity)
	}

	@Test("A row the sidebar is not listing is rejected without publishing")
	func invalidSelectionIsRejected() {
		let rememberedSelection = SettingsKeys.Internals.selectedSettingsPane.value
		defer { SettingsKeys.Internals.selectedSettingsPane.value = rememberedSelection }
		let model = SettingsModel(themeStore: AppServices.theme, fileTransfers: AppServices.fileTransfers)
		model.destinations = SettingsDestination.builtIn.filter { $0.id != .fileTransfers }
		let original = model.selection
		let marker = "__glasstual_unwritten_pane__"
		SettingsKeys.Internals.selectedSettingsPane.value = marker

		#expect(model.select(.fileTransfers) == false)
		#expect(model.selection == original)
		#expect(SettingsKeys.Internals.selectedSettingsPane.value == marker)
	}
}
