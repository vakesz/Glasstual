// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The commands offered by both input completion paths, with the same
/// visibility and script precedence as command dispatch.
enum CommandIndex {
	struct Candidate: Equatable {
		let name: String
		let isScript: Bool
	}

	static func candidates(includingDeveloperCommands: Bool, scriptCommands: [String]) -> [Candidate] {
		let scripts = Set(scriptCommands.map { $0.lowercased() }.filter(isValidScriptName))
		var result: [Candidate] = []
		for command in LocalCommand.allCases where includingDeveloperCommands || !command.isDeveloperModeOnly {
			result.append(Candidate(
				name: command.rawValue,
				isScript: command.group == .forwarded && scripts.contains(command.rawValue)
			))
		}
		for name in scripts where LocalCommand(typedName: name) == nil {
			result.append(Candidate(name: name, isScript: true))
		}
		return result
	}

	private static func isValidScriptName(_ name: String) -> Bool {
		!name.isEmpty && !name.contains("/") && !name.contains(where: \.isWhitespace)
	}
}
