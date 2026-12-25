// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// Registration, import/export filtering, and storage routing are derived
/// directly from typed key declarations. No bundled catalogue mirrors them.
@Suite("Settings catalogue")
struct SettingsCatalogTests {
	// MARK: - Declarations

	@Test("No preference name is declared twice")
	func namesAreUnique() {
		var seen: Set<String> = []

		for key in SettingsKeys.allKeys {
			#expect(seen.insert(key.name).inserted, "\(key.name) is declared more than once")
		}
	}

	@Test("Every registered declaration reaches the registration domain with its default")
	func registeredDefaultsAreRegistered() {
		SettingsRegistration.registerDefaults()

		let container = GlasstualUserDefaults.container
			.volatileDomain(forName: UserDefaults.registrationDomain)
		let standard = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)

		for key in SettingsKeys.allKeys {
			// The default nickname is re-registered at launch with a random
			// suffix, so the domain deliberately does not hold the declaration.
			guard key.name != SettingsKeys.Identity.nickname.name, let declared = key.registeredDefault else {
				continue
			}

			let domain = key.storage == .container ? container : standard

			guard let registered = domain[key.name].flatMap(PropertyListValue.init(propertyList:)) else {
				Issue.record("\(key.name) has a declared default but is not in the registration domain")
				continue
			}

			#expect(
				Self.valuesMatch(registered, declared),
				"\(key.name) registers \(registered) but declares \(declared)"
			)
		}
	}

	@Test("An unregistered declaration still reads back its declared default")
	func unregisteredDeclarationsFallBackToTheirDefault() {
		// "Notifications -> Sound Is Muted" ships no registration-domain entry,
		// so the declared default is the only thing standing between a read and
		// a zero value.
		let key = SettingsKeys.Notifications.soundIsMuted
		let original = key.storedValue
		defer { key.storedValue = original }

		key.reset()
		#expect(key.value == key.defaultValue)
	}

	// MARK: - Catalogue membership

	@Test("A name made at runtime is matched by its family")
	func familiesCoverRuntimeNames() {
		#expect(SettingsKeys.isCatalogued(SettingsKeys.Notifications.notifyAboutMentions.name))
		#expect(SettingsKeys.isCatalogued(SettingsKeys.Families.alertSuppression.pattern + "Some Prompt"))
		#expect(SettingsKeys.isCatalogued("Something Glasstual Never Wrote") == false)
	}

	/** The window-frame family is the one AppKit writes itself, so the spelling
	 asserted here is the live one: `saveFrame(usingName:)` writes
	 `NSWindow Frame ` followed by the autosave name. */
	@Test("Internal state stays out of exports while the portable transcript theme stays in")
	func excludedFamiliesAreExcluded() {
		#expect(SettingsKeys.isExcludedFromExport("NSWindow Frame Main Window"))
		#expect(SettingsKeys.isExcludedFromExport(SettingsKeys.Families.alertSuppression.pattern + "Some Prompt"))
		#expect(SettingsKeys.isExcludedFromExport(SettingsKeys.Theme.transcriptTheme.name) == false)
	}

	/// `isExcludedFromExport` gates import too, so a family that swept these up
	/// would keep them from both leaving and entering a configuration file.
	@Test("The input text-system settings are portable")
	func textSystemSettingsAreExported() {
		for key in [
			SettingsKeys.Input.automaticSpellCheck,
			SettingsKeys.Input.automaticGrammarCheck,
			SettingsKeys.Input.automaticSpellCorrection,
			SettingsKeys.Input.smartCopyPaste,
			SettingsKeys.Input.smartQuotes,
			SettingsKeys.Input.smartDashes,
			SettingsKeys.Input.smartLinks,
			SettingsKeys.Input.dataDetectors,
			SettingsKeys.Input.textReplacement,
		] {
			#expect(SettingsKeys.isExcludedFromExport(key.name) == false)
		}
	}

	/// The IRCv3 pane writes this one, so a user who switched a capability off
	/// expects it switched off on the machine they import the file into.
	@Test("The list of switched-off IRCv3 capabilities is catalogued and portable")
	func disabledCapabilitiesAreCataloguedAndExported() {
		let key = SettingsKeys.Connection.disabledCapabilities

		#expect(SettingsKeys.key(named: key.name) != nil)
		#expect(SettingsKeys.isCatalogued(key.name))
		#expect(SettingsKeys.isExcludedFromExport(key.name) == false)
		#expect(key.defaultValue.isEmpty)
	}

	@Test("Storage follows the declaration, not the call site")
	func storageFollowsDeclarations() {
		#expect(SettingsKeys.storage(for: SettingsKeys.LinkSchemes.permitted.name) == .standard)
		#expect(SettingsKeys.storage(for: "NSWindow Frame Main Window") == .standard)
		#expect(SettingsKeys.storage(for: SettingsKeys.Logging.loadHistoryLazily.name) == .container)
	}

	// MARK: - Helpers

	/// A colour is stored as its own versioned document, not as an `NSColor`
	/// keyed archive: the components come back comparable, and nothing has to
	/// unarchive a class out of the defaults store to read a setting.
	@Test("A colour round-trips as a versioned property list, not a keyed archive")
	func colorsAreStoredAsVersionedDocuments() throws {
		let color = try #require(SettingsColor(NSColor(calibratedRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)))
		let stored = try #require(color.settingObject as? Data)
		let propertyList = try #require(PropertyListSerialization.propertyList(from: stored, format: nil) as? [String: Any])
		#expect(propertyList["version"] as? Int == 1)
		#expect(propertyList["$archiver"] == nil)
		#expect(SettingsColor.settingValue(from: stored) == color)
		#expect(abs(color.red - 0.2) < 0.001)
		#expect(abs(color.green - 0.4) < 0.001)
		#expect(abs(color.blue - 0.6) < 0.001)
		#expect(abs(color.alpha - 0.8) < 0.001)

		// An NSColor keyed archive is not a colour setting.
		let archive = try NSKeyedArchiver.archivedData(withRootObject: color.color, requiringSecureCoding: true)
		#expect(SettingsColor.settingValue(from: archive) == nil)
	}

	@Test("Colors reject unsupported payload versions and nonfinite components")
	func invalidStoredColorsAreRejected() throws {
		let color = SettingsColor(red: 0.2, green: 0.4, blue: 0.6)
		let data = try #require(color.settingObject as? Data)
		var propertyList = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
		propertyList["version"] = 2
		let unsupported = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .binary, options: 0)
		#expect(SettingsColor.settingValue(from: unsupported) == nil)
		#expect(SettingsColor(red: .nan, green: 0, blue: 0).settingObject == nil)
		propertyList["version"] = 1
		propertyList["color"] = ["red": Double.infinity, "green": 0, "blue": 0, "alpha": 1]
		let nonfinite = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .binary, options: 0)
		#expect(SettingsColor.settingValue(from: nonfinite) == nil)
	}

	/** Archived colours are not byte-identical between two archives of the same
	 colour, and a number that was written as a real compares equal to the same
	 number written as an integer, so equality here is by value rather than by
	 representation. */
	private static func valuesMatch(_ lhs: PropertyListValue, _ rhs: PropertyListValue) -> Bool {
		if let lhs = SettingsColor.settingValue(from: lhs.propertyListObject),
		   let rhs = SettingsColor.settingValue(from: rhs.propertyListObject)
		{
			let components = [
				(lhs.red, rhs.red), (lhs.green, rhs.green),
				(lhs.blue, rhs.blue), (lhs.alpha, rhs.alpha),
			]

			return components.allSatisfy { abs($0.0 - $0.1) < 0.001 }
		}

		return (lhs.propertyListObject as AnyObject).isEqual(rhs.propertyListObject)
	}
}
