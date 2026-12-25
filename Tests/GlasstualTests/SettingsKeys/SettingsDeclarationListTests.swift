// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** Each domain lists the keys it declares, and `SettingsKeys.allDomains` lists
 the domains. Swift cannot enumerate static members, so what would otherwise be
 an unchecked hand-kept list is checked here against the declarations
 themselves: the source of the `Keys` directory is read back and every declared
 key has to reach its domain's list, and every domain has to reach the
 catalogue. */
@Suite("Settings declaration lists")
struct SettingsDeclarationListTests {
	/// One domain as its source file declares it.
	private struct Domain {
		let name: String
		/// The properties declared as keys, in declaration order.
		let declared: [String]
		/// The text of the `all` list, or `nil` for a domain that has none.
		let registration: String?
	}

	private static let keysDirectory = RepositoryPaths.appSources.appending(path: "SettingsKeys/Keys")

	private static func domains() throws -> [Domain] {
		let names = try FileManager.default.contentsOfDirectory(atPath: keysDirectory.path())
			.filter { $0.hasPrefix("SettingsKeys+") && $0.hasSuffix(".swift") }
			.sorted()
		try #require(names.isEmpty == false, "no settings declarations at \(keysDirectory.path())")

		return try names.flatMap { name -> [Domain] in
			let source = try String(contentsOf: keysDirectory.appending(path: name), encoding: .utf8)
			return source.components(separatedBy: "\n\tenum ").dropFirst().compactMap { block in
				guard let name = block.prefix(while: { $0 != " " }).nilIfEmpty else { return nil }
				let halves = block.components(separatedBy: "\n\t\tstatic let all: [any AnySettingsKey]")
				return Domain(
					name: String(name),
					declared: declaredKeys(in: halves[0]),
					registration: halves.count > 1 ? halves[1] : nil
				)
			}
		}
	}

	/// The properties a block declares as settings keys, by the shape of the
	/// declaration rather than by its type, which the source does not spell.
	private static func declaredKeys(in block: String) -> [String] {
		block.components(separatedBy: "\n\t\tstatic let ").dropFirst().compactMap { declaration in
			let parts = declaration.components(separatedBy: " = ")
			guard parts.count > 1,
			      parts[1].hasPrefix("SettingsKey(") || parts[1].hasPrefix("UntypedSettingsKey(")
			else { return nil }
			return parts[0].split(separator: ":", maxSplits: 1).first?.nilIfEmpty.map(String.init)
		}
	}

	@Test("Every declared key reaches its own domain's list")
	func declaredKeysAreRegistered() throws {
		try #require(Self.domains().contains { $0.declared.isEmpty == false }, "no declaration was found to check")
		for domain in try Self.domains() where domain.declared.isEmpty == false {
			let registration = try #require(
				domain.registration,
				"\(domain.name) declares keys but has no list of them"
			)
			/* Whole names, so a key that is a prefix of a listed one is still missing. */
			let listed = Set(
				registration.prefix { $0 != "]" }
					.split { $0.isLetter == false && $0.isNumber == false && $0 != "_" }
					.map(String.init)
			)
			for key in domain.declared {
				#expect(
					listed.contains(key),
					"SettingsKeys.\(domain.name).\(key) is declared but is in no list"
				)
			}
		}
	}

	@Test("Every domain that declares keys reaches the catalogue")
	func everyDomainIsCatalogued() throws {
		try #require(Self.domains().contains { $0.registration != nil }, "no list was found to check")
		let catalogue = try String(
			contentsOf: Self.keysDirectory.deletingLastPathComponent().appending(path: "SettingsCatalog.swift"),
			encoding: .utf8
		)
		for domain in try Self.domains() where domain.registration != nil {
			#expect(
				catalogue.contains("\(domain.name).all"),
				"SettingsKeys.\(domain.name) is not in SettingsKeys.allDomains"
			)
		}
	}
}

private extension Substring {
	var nilIfEmpty: Self? {
		isEmpty ? nil : self
	}
}
