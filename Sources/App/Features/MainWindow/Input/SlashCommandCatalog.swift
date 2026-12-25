// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

struct SlashCommandSuggestion: Identifiable, Equatable {
	let name: String
	let description: String
	let syntax: String
	let argumentHint: String
	let isScript: Bool

	var id: String {
		name
	}
}

/// Describes the same commands accepted by the dispatcher without running them.
enum SlashCommandCatalog {
	/// Every command that can be typed, by name.
	static func all(
		includingDeveloperCommands: Bool = false,
		scriptCommands: [String] = []
	) -> [SlashCommandSuggestion] {
		CommandIndex.candidates(
			includingDeveloperCommands: includingDeveloperCommands,
			scriptCommands: scriptCommands
		).compactMap { candidate -> SlashCommandSuggestion? in
			if candidate.isScript {
				return scriptSuggestion(name: candidate.name)
			}
			guard let command = LocalCommand(typedName: candidate.name),
			      let help = SlashCommandHelp.byCommand[command]
			else { return nil }
			return help.suggestion(for: command)
		}
		.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}

	/** The line that starts the command `name`, ready to be finished.

	 `query` is what was typed to find the command. When that is itself a command
	 line, what follows its name is kept. */
	static func line(for name: String, typedAs query: String) -> String {
		let typed = query.drop(while: \.isWhitespace)
		guard typed.hasPrefix("/"), let nameEnd = typed.firstIndex(where: \.isWhitespace) else {
			return "/" + name + " "
		}
		return "/" + name + typed[nameEnd...]
	}

	static func suggestions(
		for text: String,
		selection: NSRange,
		includingDeveloperCommands: Bool = false,
		scriptCommands: [String] = []
	) -> [SlashCommandSuggestion] {
		guard let request = SlashCommandRequest(text: text, selection: selection) else { return [] }
		let results = all(includingDeveloperCommands: includingDeveloperCommands, scriptCommands: scriptCommands)
			.filter { matches($0.name, request: request) }
		return results.filter { $0.name == request.commandName } + results.filter { $0.name != request.commandName }
	}

	private static func matches(_ name: String, request: SlashCommandRequest) -> Bool {
		request.isEditingCommand ? name.hasPrefix(request.commandPrefix) : name == request.commandName
	}

	private static func scriptSuggestion(name: String) -> SlashCommandSuggestion {
		SlashCommandSuggestion(
			name: name,
			description: String(localized: .SlashCommands.descriptionScript),
			syntax: String(localized: .SlashCommands.syntaxWithArguments(name, String(localized: .SlashCommands.syntaxArguments))),
			argumentHint: String(localized: .SlashCommands.hintScript),
			isScript: true
		)
	}
}
