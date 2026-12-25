// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppIntents

/** A configured server, as the Focus filter's network picker lists it.

 Saved Focus filters store the name of this type and its `id`. */
nonisolated struct FocusNetworkEntity: AppEntity {
	static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("network", table: "FocusFilter"))
	static let defaultQuery = FocusNetworkQuery()

	let id: String
	let name: String

	var displayRepresentation: DisplayRepresentation {
		DisplayRepresentation(title: "\(name)")
	}
}

nonisolated struct FocusNetworkQuery: EntityQuery {
	func entities(for identifiers: [String]) async throws -> [FocusNetworkEntity] {
		await FocusNetworkCatalog.networks().filter { identifiers.contains($0.id) }
	}

	func suggestedEntities() async throws -> [FocusNetworkEntity] {
		await FocusNetworkCatalog.networks()
	}
}

/// The servers Shortcuts lists, under the same names.
nonisolated enum FocusNetworkCatalog {
	@MainActor
	static func networks() -> [FocusNetworkEntity] {
		IntentCatalog.servers().map { FocusNetworkEntity(id: $0.id, name: $0.name) }
	}
}
