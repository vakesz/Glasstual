// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Script command catalog")
struct ScriptCatalogTests {
	@Test("Discovery is deterministic, custom-first, regular-file-only and case-insensitive for AppleScript")
	func discoveryClassifiesAndResolvesCollisions() throws {
		let manager = FileManager.default
		let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		let custom = root.appendingPathComponent("custom", isDirectory: true)
		try manager.createDirectory(at: custom, withIntermediateDirectories: true)
		defer { try? manager.removeItem(at: root) }
		for name in ["HELLO.SCPT", "collision.sh", "collision.scpt", "join.scpt", "DATE.scpt", "ignored.txt", ".hidden.scpt"] {
			try Data().write(to: custom.appendingPathComponent(name))
		}
		try manager.setAttributes(
			[.posixPermissions: 0o755],
			ofItemAtPath: custom.appendingPathComponent("collision.sh").path
		)
		try manager.setAttributes(
			[.posixPermissions: 0o755],
			ofItemAtPath: custom.appendingPathComponent("HELLO.SCPT").path
		)
		try manager.createDirectory(
			at: custom.appendingPathComponent("directory.scpt"),
			withIntermediateDirectories: false
		)
		try manager.createSymbolicLink(
			at: custom.appendingPathComponent("link.scpt"),
			withDestinationURL: custom.appendingPathComponent("HELLO.SCPT")
		)

		let catalog = ScriptCatalog.discover(customURL: custom, forbiddenCommands: ["join"])
		#expect(Set(catalog.commandsByName.keys) == ["hello", "collision", "date", "moti"])
		let hello = try #require(UserScript(url: custom.appendingPathComponent("HELLO.SCPT")))
		#expect(hello.kind == .appleScript)
		#expect(filename(of: catalog.commandsByName["hello"]) == "HELLO.SCPT")
		#expect(filename(of: catalog.commandsByName["collision"]) == "collision.scpt")
		#expect(filename(of: catalog.commandsByName["date"]) == "DATE.scpt")
		#expect(catalog.commandsByName["moti"] == .bundled(.moti))
		#expect(UserScript(url: custom.appendingPathComponent("collision.sh"))?.kind == .unixExecutable)
		#expect(ScriptCatalog.discover(customURL: custom, forbiddenCommands: ["join"]).commandsByName ==
			catalog.commandsByName)
	}

	private func filename(of command: ScriptCommand?) -> String? {
		guard case let .custom(script) = command else { return nil }
		return script.url.lastPathComponent
	}
}
