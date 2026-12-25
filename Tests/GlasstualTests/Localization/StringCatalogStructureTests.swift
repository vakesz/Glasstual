// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

/// Structural guarantees for every String Catalog in the repository.
///
/// These replace the entry counts and value digests the migration used to
/// pin: a count tells you a key was added or removed but not whether the
/// catalog is still usable, and it fails on every legitimate edit. What
/// actually has to hold is that Xcode can generate a distinct symbol for
/// every key, that no key is left looking dead, and that the placeholders
/// are internally consistent.
@Suite("String Catalog structure")
struct StringCatalogStructureTests {
	@Test("Every entry opts into symbol generation or is manually extracted")
	func entriesAreEligibleForSymbolGeneration() throws {
		for catalog in try StringCatalog.all() {
			for (key, entry) in catalog.strings {
				#expect(entry.generatesSymbol ?? (entry.extractionState == "manual"), "\(catalog.name):\(key)")
			}
		}
	}

	/// A key whose generated symbol collides with another key's is silently
	/// unreachable from Swift, so uniqueness is the property that matters
	/// rather than the spelling of any one key.
	@Test("Every key generates a distinct Swift symbol")
	func keysGenerateDistinctSymbols() throws {
		for catalog in try StringCatalog.all() {
			var symbols: [String: String] = [:]
			for key in catalog.strings.keys.sorted() {
				let symbol = StringCatalog.generatedSymbol(for: key)
				#expect(symbol.isEmpty == false, "\(catalog.name):\(key)")
				#expect(
					symbols[symbol] == nil,
					"\(catalog.name): “\(key)” and “\(symbols[symbol] ?? "")” both generate \(symbol)"
				)
				symbols[symbol] = key
			}
		}
	}

	/// Xcode offers to delete stale keys. Anything selected at runtime has to
	/// be marked "manual" instead, or a catalog clean-up silently removes it.
	@Test("No entry is left marked stale")
	func noEntryIsStale() throws {
		for catalog in try StringCatalog.all() {
			for (key, entry) in catalog.strings {
				#expect(entry.extractionState != "stale", "\(catalog.name):\(key)")
			}
		}
	}

	@Test("Every entry carries a translated English value")
	func everyEntryHasEnglish() throws {
		for catalog in try StringCatalog.all() {
			for (key, entry) in catalog.strings {
				let english = try #require(entry.localizations["en"], "\(catalog.name):\(key)")
				let units = english.stringUnits
				#expect(units.isEmpty == false, "\(catalog.name):\(key)")
				for unit in units {
					#expect(unit.state == "translated", "\(catalog.name):\(key)")
				}
			}
		}
	}

	/** A language with a handful of translated entries still becomes one the
	 bundle declares, so a person who prefers it gets it as the application's
	 localization: two stray Hungarian strings made the notification speech
	 voice Hungarian while every string it spoke was English. A language is
	 therefore either translated throughout or not supplied at all. */
	@Test("A translation language covers every entry of every catalog")
	func translationsAreComplete() throws {
		let catalogs = try StringCatalog.all()
		let languages = Set(catalogs.flatMap { catalog in
			catalog.strings.values.flatMap(\.localizations.keys)
		}).subtracting(catalogs.map(\.sourceLanguage))

		for language in languages.sorted() {
			for catalog in catalogs {
				for (key, entry) in catalog.strings {
					#expect(entry.localizations[language] != nil, "\(catalog.name):\(key) has no \(language) translation")
				}
			}
		}
	}

	@Test("Every supplied translation preserves argument positions and types")
	func placeholdersAreConsistent() throws {
		for catalog in try StringCatalog.all() {
			for (key, entry) in catalog.strings {
				let english = try #require(entry.localizations[catalog.sourceLanguage], "\(catalog.name):\(key)")
				var sourceShapes: [String: String] = [:]
				for (path, unit) in english.addressedStringUnits() {
					sourceShapes[path] = try StringCatalog.placeholderShape(
						of: unit.value,
						substitutions: english.substitutions ?? [:]
					)
				}
				#expect(sourceShapes.isEmpty == false, "\(catalog.name):\(key)")

				for (language, localization) in entry.localizations {
					let units = localization.addressedStringUnits()
					#expect(units.isEmpty == false, "\(catalog.name):\(key):\(language)")
					let substitutions = localization.substitutions ?? [:]
					for (path, unit) in units {
						let shape = try StringCatalog.placeholderShape(of: unit.value, substitutions: substitutions)
						let position = path.isEmpty ? "" : " at \(path)"

						guard let expected = sourceShapes[path] else {
							/* A plural category the source language has no form
							 for — Hungarian's "few" under an English "one" and
							 "other" — has no counterpart to compare against, so
							 it has to match one of the forms English does have. */
							#expect(
								sourceShapes.values.contains(shape),
								"\(catalog.name):\(key):\(language)\(position) changes the argument contract: \(unit.value)"
							)
							continue
						}

						#expect(
							shape == expected,
							"\(catalog.name):\(key):\(language)\(position) changes the argument contract: \(unit.value)"
						)
					}
				}
			}
		}
	}

	/** A model-translated unit stays `needs_review` until a native speaker has
	 checked it. Substitution forms are read too, which the placeholder
	 comparison above does not reach. */
	@Test("Hungarian and German match every English variant, its text, state and formatting")
	func translationVariantsMatchEnglish() throws {
		let argument = try NSRegularExpression(pattern: #"%(?:\d+\$)?(?:ll|l)?(?:arg|[@diu])"#)

		func arguments(in text: String) -> [String] {
			argument.matches(in: text, range: NSRange(text.startIndex..., in: text))
				.map { (text as NSString).substring(with: $0.range) }
				.sorted()
		}

		// IRC formatting characters, which are invisible in a catalog editor.
		func controls(in text: String) -> [UInt32] {
			text.unicodeScalars.map(\.value).filter { $0 < 32 && [9, 10, 13].contains($0) == false }.sorted()
		}

		for catalog in try StringCatalog.all() {
			for (key, entry) in catalog.strings {
				let english = try #require(entry.localizations[catalog.sourceLanguage], "\(catalog.name):\(key)")
				let originals = Dictionary(uniqueKeysWithValues: english.unitsIncludingSubstitutions())

				for language in ["hu", "de"] {
					let name = "\(catalog.name):\(key):\(language)"
					let translation = try #require(entry.localizations[language], "\(name)")
					let translated = Dictionary(uniqueKeysWithValues: translation.unitsIncludingSubstitutions())
					#expect(Set(originals.keys) == Set(translated.keys), "\(name) has other variants than English")

					for (path, source) in originals {
						guard let target = translated[path] else { continue }
						#expect(source.state == "translated", "\(catalog.name):\(key) has unfinished English")
						#expect(["translated", "needs_review"].contains(target.state), "\(name) is \(target.state)")
						#expect(source.value.isEmpty || target.value.isEmpty == false, "\(name) is empty")
						#expect(controls(in: source.value) == controls(in: target.value), "\(name) changes IRC formatting")
						if path.hasPrefix("substitutions.") {
							#expect(arguments(in: source.value) == arguments(in: target.value), "\(name) changes arguments")
						}
					}
				}
			}
		}
	}
}

// MARK: - Catalog reading

private struct StringCatalog: Decodable {
	let sourceLanguage: String
	let strings: [String: Entry]
	var name = ""

	private enum CodingKeys: String, CodingKey {
		case sourceLanguage, strings
	}

	struct Entry: Decodable {
		var extractionState: String?
		var generatesSymbol: Bool?
		var localizations: [String: Localization] = [:]
	}

	struct Substitution: Decodable {
		let argNum: Int
		let formatSpecifier: String
		var variations: [String: [String: Localization]]?
	}

	struct Localization: Decodable {
		var stringUnit: StringUnit?
		var substitutions: [String: Substitution]?
		var variations: [String: [String: Localization]]?

		/** Every unit this localization holds, each under the variation path
		 that reaches it: `""` for a plain string, `"plural.one"`, or
		 `"device.mac.plural.other"` where both vary.

		 The path is what makes two languages comparable. English spells the
		 count out in one plural form and omits it in another — "the first one
		 is here" beside "the first %ld are here" — so the forms of one string
		 do not share an argument contract, only the same form across languages
		 does. */
		func addressedStringUnits(under path: String = "") -> [(path: String, unit: StringUnit)] {
			let own = stringUnit.map { [(path, $0)] } ?? []

			return own + (variations ?? [:]).sorted { $0.key < $1.key }.flatMap { dimension, cases in
				cases.sorted { $0.key < $1.key }.flatMap { name, localization in
					localization.addressedStringUnits(
						under: path.isEmpty ? "\(dimension).\(name)" : "\(path).\(dimension).\(name)"
					)
				}
			}
		}

		var stringUnits: [StringUnit] {
			addressedStringUnits().map(\.unit)
		}

		/// The same units, and those of every `%#@name@` substitution under
		/// `substitutions.name`.
		func unitsIncludingSubstitutions() -> [(String, StringUnit)] {
			var units = addressedStringUnits().map { ($0.path, $0.unit) }
			for (name, substitution) in substitutions ?? [:] {
				let forms = Localization(variations: substitution.variations)
				units += forms.addressedStringUnits(under: "substitutions.\(name)").map { ($0.path, $0.unit) }
			}
			return units
		}
	}

	struct StringUnit: Decodable {
		let state: String
		let value: String
	}

	static func all() throws -> [StringCatalog] {
		guard let walker = FileManager.default.enumerator(at: RepositoryPaths.sources, includingPropertiesForKeys: nil)
		else {
			throw ContractError.missingCatalogs
		}

		var catalogs: [StringCatalog] = []
		for case let url as URL in walker where url.pathExtension == "xcstrings" {
			var catalog = try JSONDecoder().decode(StringCatalog.self, from: Data(contentsOf: url))
			catalog.name = url.deletingPathExtension().lastPathComponent
			catalogs.append(catalog)
		}
		guard catalogs.isEmpty == false else { throw ContractError.missingCatalogs }
		return catalogs.sorted { $0.name < $1.name }
	}

	/// Xcode capitalises each `-` separated word, joins them, then lowercases
	/// the leading character when it is a letter.
	static func generatedSymbol(for key: String) -> String {
		let joined = key
			.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
			.map { $0.prefix(1).uppercased() + $0.dropFirst() }
			.joined()
		guard let first = joined.first else {
			return joined
		}
		return first.isLetter ? first.lowercased() + joined.dropFirst() : "_" + joined
	}

	/** Compare argument slots, not textual order or presentation flags. A
	 translation can repeat an argument but cannot change its ABI type.

	 A `%#@name@` reference is an argument like any other: the slot it fills and
	 the type it prints come from the substitution the localization declares,
	 not from the text, so `substitutions` has to be the ones that belong to the
	 value being read. */
	static func placeholderShape(
		of value: String,
		substitutions: [String: Substitution] = [:]
	) throws -> String {
		/* The substitution reference comes first in the alternation: its `%#@`
		 prefix is otherwise a well-formed `%@` conversion with a `#` flag. */
		let pattern = try NSRegularExpression(
			pattern: #"%%|%#@([A-Za-z0-9_]+)@"#
				+ #"|%(?:(\d+)\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(hh|h|ll|l|q|j|z|t|L)?([@diouxXeEfgGaAcsp])"#
		)
		let range = NSRange(value.startIndex ..< value.endIndex, in: value)
		var slots: [Int: String] = [:]
		var nextIndex = 1
		var positional: Bool?

		func claim(_ index: Int, as type: String) throws {
			guard slots[index] == nil || slots[index] == type else { throw ContractError.conflictingTypes }
			slots[index] = type
		}

		for match in pattern.matches(in: value, range: range) {
			let token = (value as NSString).substring(with: match.range)
			if token == "%%" {
				continue
			}
			if match.range(at: 1).location != NSNotFound {
				let name = (value as NSString).substring(with: match.range(at: 1))
				guard let substitution = substitutions[name] else { throw ContractError.unknownSubstitution }
				try claim(substitution.argNum, as: Self.slotType(of: substitution.formatSpecifier))
				continue
			}
			let explicit = match.range(at: 2).location != NSNotFound
			guard positional == nil || positional == explicit else { throw ContractError.mixedPositions }
			positional = explicit
			let index = explicit ? Int((value as NSString).substring(with: match.range(at: 2))) ?? 0 : nextIndex
			nextIndex += 1
			let length = match.range(at: 3).location == NSNotFound ? "" : (value as NSString)
				.substring(with: match.range(at: 3))
			try claim(index, as: Self.slotType(of: length + (value as NSString).substring(with: match.range(at: 4))))
		}
		if let highest = slots.keys.max() {
			guard highest > 0, Set(slots.keys) == Set(1 ... highest) else { throw ContractError.missingPosition }
		}
		return slots.keys.sorted().map { "\($0):\(slots[$0] ?? "")" }.joined(separator: " ")
	}

	/// A format specifier reduced to the ABI type it prints, so that `%i` and
	/// `%d`, or `%e` and `%f`, compare equal.
	private static func slotType(of specifier: String) -> String {
		let length = specifier.dropLast()
		let kind = switch specifier.last {
		case "d", "i": "d"
		case "o", "u", "x", "X": "u"
		case "e", "E", "f", "g", "G", "a", "A": "f"
		case let conversion?: String(conversion)
		case nil: ""
		}
		return length + kind
	}

	private enum ContractError: Error {
		case mixedPositions, conflictingTypes, missingPosition, missingCatalogs, unknownSubstitution
	}
}
