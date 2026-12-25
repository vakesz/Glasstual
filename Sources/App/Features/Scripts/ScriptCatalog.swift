// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What runs when a catalogued command is typed.
nonisolated enum ScriptCommand: Equatable, Sendable {
	case bundled(BundledScriptCommand)
	case custom(UserScript)
}

nonisolated struct ScriptCatalog: Sendable {
	var commandsByName: [String: ScriptCommand] = [:]
	var customScriptsURL: URL?

	/// The scripts in `customURL`, then the bundled commands whose names no
	/// script took.
	static func discover(customURL: URL?, forbiddenCommands: Set<String>) -> Self {
		var result = Self(customScriptsURL: customURL)
		let entries = customURL.flatMap {
			try? FileManager.default.contentsOfDirectory(
				at: $0,
				includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
				options: [.skipsHiddenFiles]
			)
		} ?? []
		// Of two files with one command name, the literal filename wins.
		for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
			let command = url.deletingPathExtension().lastPathComponent.lowercased()
			guard !command.isEmpty, !forbiddenCommands.contains(command),
			      result.commandsByName[command] == nil,
			      let script = UserScript(url: url)
			else { continue }
			result.commandsByName[command] = .custom(script)
		}
		for bundled in BundledScriptCommand.allCases
			where !forbiddenCommands.contains(bundled.rawValue) && result.commandsByName[bundled.rawValue] == nil
		{
			result.commandsByName[bundled.rawValue] = .bundled(bundled)
		}
		return result
	}
}
