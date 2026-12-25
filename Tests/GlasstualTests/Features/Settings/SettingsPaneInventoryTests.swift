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

	/** A setting nobody can change is one only a decision can justify, so each
	 is listed here with the reason. A new key with no presentation fails until
	 it gets a control or a line. */
	@Test("Every key without a pane is listed with its reason")
	func keysWithoutAPaneAreListed() {
		let reasons: [(key: any AnySettingsKey, reason: String)] = [
			(SettingsKeys.Identity.onboardingCompleted, "Internal; Help > Welcome opens onboarding again"),
			(SettingsKeys.Internals.selectedSettingsPane, "Internal; the last pane shown"),
			(SettingsKeys.Logging.scrollbackDatabaseFileName, "Internal; changing it would lose the history"),
			(SettingsKeys.Logging.transcriptFolderBookmark, "Folder picker in Advanced"),
			(SettingsKeys.FileTransfers.downloadFolderBookmark, "Folder picker in File Transfers"),
			(SettingsKeys.MainWindow.sidebarVisible, "View menu"),
			(SettingsKeys.MainWindow.memberListVisible, "View menu"),
			(SettingsKeys.MainWindow.textSizeMultiplier, "View menu"),
			(SettingsKeys.MainWindow.sidebarSelection, "Internal; restored state"),
			(SettingsKeys.MainWindow.favoritesExpanded, "Internal; restored state"),
			(SettingsKeys.MainWindow.sidebarWidth, "Dragging the column edge"),
			(SettingsKeys.MainWindow.memberListWidth, "Dragging the column edge"),
			(SettingsKeys.Reactions.recent, "Internal; replaced by use"),
			(SettingsKeys.Messages.nicknameColorStyleOverrides, "Change Color in the member menu and /setcolor"),
			(SettingsKeys.Rules.messageRules, "Rules pane, which edits them as a whole"),
			(SettingsKeys.Sessions.serverSessions, "Server and channel properties"),
			(SettingsKeys.Connection.serverApprovals, "Forget, in server properties"),
			(SettingsKeys.Connection.stsPolicies, "Internal security state"),
		]
		let hidden = SettingsKeys.allKeys.filter { $0.shown == nil }.map(\.name)

		#expect(Set(hidden) == Set(reasons.map(\.key.name)))
	}

	/// The other direction of `paneKeysDeclareTheirPresentation`: a key that
	/// says a pane shows it has a control there.
	@Test("Every key that declares where it is shown is drawn by a pane")
	func shownKeysAreDrawn() throws {
		/* Drawn through the type that owns them, so no pane names the key. */
		let drawnThrough = [
			"Theme.transcriptTheme": "TranscriptThemeSection(",
		]
		let panes = try sources(in: "Features/Settings/Panes").map(\.text).joined()
		let named = Set(panes.matches(of: /SettingsKeys\.([A-Z]\w*)\.([a-z]\w*)/).map { "\($0.1).\($0.2)" })
		let shown = try declarations().filter { $0.value.contains("shown: ") }.keys

		#expect(shown.count > 100)
		for name in shown.sorted() {
			if let owner = drawnThrough[name] {
				#expect(panes.contains(owner), "\(owner) is in no pane")
			} else {
				#expect(named.contains(name), "no pane draws SettingsKeys.\(name)")
			}
		}

		/* The badge keys are made in a loop over their modes. */
		#expect(panes.contains("UserListModeBadge.allCases"))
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
