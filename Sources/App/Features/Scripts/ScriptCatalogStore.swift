// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The user scripts the application can run as commands.

 A scan reads the user's scripts folder off the main actor and publishes what
 it found here, along with the commands Glasstual ships. Everything that reads the catalog —
 command dispatch, nickname completion, Settings — is main-actor, so the
 controller is too, and a scan is an `await` rather than a lock. */
@MainActor
final class ScriptCatalogStore {
	private var catalog: ScriptCatalog {
		didSet { commandNames = Self.sortedCommandNames(of: catalog) }
	}

	/// The catalog's command names in order, kept for the completion and
	/// dispatch paths that ask on every keystroke and recomputed only when a
	/// scan publishes a catalog.
	private(set) var commandNames: [String]

	init(catalog: ScriptCatalog = ScriptCatalog()) {
		self.catalog = catalog
		commandNames = Self.sortedCommandNames(of: catalog)
	}

	private static func sortedCommandNames(of catalog: ScriptCatalog) -> [String] {
		catalog.commandsByName.keys.sorted()
	}

	/** Which scan the published catalog came from.

	 Two scans can be in flight at once — the one at launch and one a Finder
	 edit started — and they can land in either order, so a scan whose
	 generation is no longer the newest reserved one has been overtaken and its
	 catalog is dropped. */
	private var generation = 0

	/// Rebuilds the catalog without blocking command entry or Settings.
	/// Launch, activation and a completed import all call this, so Finder edits
	/// are picked up while the application stays open.
	func refreshCommands() {
		generation += 1
		let reserved = generation
		Task { [weak self] in
			let scanned = await Self.scan()
			self?.publish(scanned, generation: reserved)
		}
	}

	func publish(_ catalog: ScriptCatalog, generation: Int) {
		guard generation == self.generation else { return }
		self.catalog = catalog
	}

	var customScriptsURL: URL? {
		catalog.customScriptsURL
	}

	@concurrent
	private static func scan() async -> ScriptCatalog {
		ScriptCatalog.discover(
			customURL: ApplicationPaths.customScriptsURL,
			forbiddenCommands: Set(forbiddenCommandNames())
		)
	}

	private nonisolated static func forbiddenCommandNames() -> [String] { // nonisolated: pure
		BundleResources.array(
			fromResources: StaticStoreResource.name,
			key: StaticStoreResource.forbiddenScriptCommandsKey
		)?.compactMap(\.string) ?? []
	}
}

/// The dispatch path's view of the catalog: the command dispatcher asks whether
/// a script claims a command, and the answer runs it. Nothing under `Chat/` or
/// `IRCProtocol` names a script, a path or a language.
extension ScriptCatalogStore {
	func runScript(forOutgoingCommand command: String, input: String, target: String?, on session: ServerSession) -> Bool {
		switch catalog.commandsByName[command.lowercased()] {
		case let .bundled(command): session.execute(command, input: input, target: target)
		case let .custom(script): session.execute(script, input: input, target: target)
		case nil: return false
		}

		return true
	}
}
