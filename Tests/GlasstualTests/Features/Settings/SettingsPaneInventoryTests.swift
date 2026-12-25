// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The Settings window is SwiftUI over the typed key store; these check that
/// what a pane shows is what the declarations say it shows.
@MainActor
@Suite("Settings pane inventory")
struct SettingsPaneInventoryTests {
	/** Nothing shows a raw defaults name to anyone: an import preview names the
	 settings it is about to change by the words beside their controls. */
	@Test("Every key a pane shows has a name the window can show")
	func shownKeysHaveDisplayNames() {
		for pane in SettingsPane.allCases {
			for key in SettingsKeys.keys(shownIn: pane) {
				let displayName = SettingsKeys.displayName(forKeyNamed: key.name)
				#expect(displayName?.isEmpty == false, "\(pane.rawValue) shows \(key.name) with no name of its own")
				/* A defaults name is a path, not a phrase: "Settings ->
				 Something" reaching an alert is exactly what this rules out. */
				#expect(
					displayName?.contains(" -> ") == false,
					"\(pane.rawValue) shows \(key.name) under its defaults name"
				)
			}
		}
	}

	/// A key no pane shows has no name worth printing either, so the lookup
	/// says so rather than handing back the defaults spelling.
	@Test("A key no pane shows has no display name")
	func hiddenKeysHaveNoDisplayName() {
		#expect(SettingsKeys.displayName(forKeyNamed: "Not A Preference") == nil)
		#expect(SettingsKeys.displayName(forKeyNamed: SettingsKeys.Internals.selectedSettingsPane.name) == nil)
	}

	/** A control whose key declares no presentation is one that Settings search
	 cannot find and an import preview cannot name. Swift cannot list what a view
	 reads, so the panes' source is compared with the declarations' source. */
	@Test("Every key a pane names declares where it is shown")
	func paneKeysDeclareTheirPresentation() throws {
		let declarations = try declarations()
		var checked = 0

		for (file, source) in try sources(in: "Features/Settings/Panes") {
			for match in source.matches(of: /SettingsKeys\.([A-Z]\w*)\.([a-z]\w*)/) {
				let name = "\(match.1).\(match.2)"
				guard let declaration = declarations[name] else { continue }
				checked += 1
				#expect(declaration.contains("shown: "), "\(file) uses SettingsKeys.\(name), which declares no presentation")
			}
		}

		#expect(checked > 100)
	}

	/// The text of each `static let` key declaration, by `Domain.key`.
	private func declarations() throws -> [String: String] {
		var declarations: [String: String] = [:]
		for (_, source) in try sources(in: "SettingsKeys/Keys") {
			for domain in source.components(separatedBy: "\n\tenum ").dropFirst() {
				let domainName = domain.prefix { $0 != " " }
				for declaration in domain.components(separatedBy: "\n\t\tstatic let ").dropFirst() {
					let parts = declaration.components(separatedBy: " = ")
					guard parts.count > 1, parts[1].hasPrefix("SettingsKey(") else { continue }
					let keyName = parts[0].prefix { $0 != ":" }
					declarations["\(domainName).\(keyName)"] = declaration
				}
			}
		}
		return declarations
	}

	private func sources(in directory: String) throws -> [(name: String, text: String)] {
		let directory = RepositoryPaths.appSources.appending(path: directory)
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path())
			.filter { $0.hasSuffix(".swift") }
		try #require(names.isEmpty == false, "no source files at \(directory.path())")
		return try names.sorted().map { name in
			try (name, String(contentsOf: directory.appending(path: name), encoding: .utf8))
		}
	}
}
