// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/** One shape for every name this application stores a setting under:
 `Group -> Name`, in Title Case words, with the group naming the domain the key
 is declared in. Two of the declarations carry a name that belongs to the
 framework that reads it rather than to us, and AppKit writes the window frames
 itself, so those three are spelled the way those frameworks spell them. */
@Suite("Settings key naming")
struct SettingsKeyNamingTests {
	/// The group of every `SettingsKeys` domain, plus the one key family whose
	/// names are made at runtime rather than declared in a domain.
	private static let groups: Set<String> = [
		"Identity", "Connection", "Sessions", "Commands", "Messages", "Logging",
		"Appearance", "Theme", "Badges", "Main Window", "Notifications", "Input",
		"Highlights", "Reactions", "File Transfers", "Rules", "Internals",
		"Link Schemes", "Alerts", "Spotlight", "Interaction",
	]

	/// Names Foundation and AppKit read out of the application's own domain
	/// under their own spelling.
	private static let systemOwned: Set<String> = ["AppleLanguages", "NSAppSleepDisabled"]

	@Test("Every declared key is named Group -> Name")
	func declaredNamesAreGrouped() {
		for key in SettingsKeys.allKeys where Self.systemOwned.contains(key.name) == false {
			let parts = key.name.components(separatedBy: " -> ")
			guard parts.count >= 2, parts.allSatisfy({ $0.isEmpty == false }) else {
				Issue.record("\(key.name) is not named \"Group -> Name\"")
				continue
			}

			#expect(Self.groups.contains(parts[0]), "\(key.name) is under no declared group")
			#expect(Self.isTitleCase(key.name), "\(key.name) is not in Title Case words")
		}
	}

	@Test("Every key family is named the same way")
	func familyPatternsAreGrouped() {
		for family in SettingsKeys.allFamilies {
			// AppKit writes a saved frame itself, under its own prefix plus the
			// window's autosave name.
			guard family.pattern != "NSWindow Frame " else { continue }

			let group = family.pattern.components(separatedBy: " -> ")[0]
			#expect(Self.groups.contains(group), "\(family.pattern) is under no declared group")
			#expect(Self.isTitleCase(family.pattern), "\(family.pattern) is not in Title Case words")
		}
	}

	/// Two names spelled out, so the scheme is legible here and a shell script
	/// or a plist fixture that has to hold a literal has something to check
	/// itself against.
	@Test("The scheme reads the way the shipped names do")
	func namesReadAsGroupThenName() {
		#expect(SettingsKeys.Connection.confirmQuit.name == "Connection -> Confirm Quit")
		#expect(SettingsKeys.Sessions.serverSessions.name == "Sessions -> Server Sessions")
		/* The end-to-end harness reads these two back from a run's settings. */
		#expect(SettingsKeys.Interaction.style.name == "Interaction -> Style")
		#expect(SettingsKeys.Theme.transcriptTheme.name == "Theme -> Transcript Theme")
		/* And seeds these three for the website screenshots. */
		#expect(SettingsKeys.Appearance.preferredAppearance.name == "Appearance -> Preferred Appearance")
		#expect(SettingsKeys.Notifications.notifyAboutMentions.name == "Notifications -> Notify About Mentions")
		#expect(SettingsKeys.Notifications.notifyAboutChannelMessages.name == "Notifications -> Notify About Channel Messages")
		#expect(SettingsKeys.Notifications.displayDockBadge.name == "Notifications -> Display Dock Badge")
	}

	// MARK: - The plist fixture that holds literals

	/// Read from the source tree rather than bundled, so the file a reviewer
	/// edits is the file the test reads.
	private static var startupFixture: URL {
		RepositoryPaths.corpora.appending(path: "E2E/Startup.plist")
	}

	/** The E2E startup fixture spells its keys and its enumerated values out as
	 literals, so nothing in it is compiler-checked.

	 A key the declarations no longer name would be ignored at launch, and an
	 integer whose case was renumbered would quietly mean a different setting --
	 the fixture's address source is what stops a DCC scenario from asking a
	 router for an address. Both are checked here rather than in the real-app
	 gate, which needs a signed app and Accessibility. */
	@Test("Every key and enumerated value the startup fixture names is declared")
	func startupFixtureNamesDeclaredKeysAndCases() throws {
		let object = try PropertyListSerialization.propertyList(
			from: Data(contentsOf: Self.startupFixture), options: [], format: nil
		)
		let fixture = try #require(object as? [String: Any])

		for (name, value) in fixture {
			#expect(SettingsKeys.isCatalogued(name), "\(name) is not declared")

			let stored = try #require(PropertyListValue(propertyList: value), "\(name) is not a property list")
			#expect(
				SettingsKeys.coerce(stored, forKey: name) != nil,
				"\(name) holds a value its declaration refuses"
			)
		}

		#expect(
			fixture[SettingsKeys.FileTransfers.ipAddressDetectionMethod.name] as? UInt
				== FileTransferIPAddressSource.manual.rawValue
		)
		#expect(
			fixture[SettingsKeys.FileTransfers.requestReplyAction.name] as? UInt
				== FileTransferRequestBehavior.openDialog.rawValue
		)
	}

	/// A word may start with a digit or a symbol -- a mode badge is `+y`, a
	/// shortcut is `Command+W` -- but never with a lower-case letter.
	private static func isTitleCase(_ name: String) -> Bool {
		name.split(separator: " ").allSatisfy { word in
			word == "->" || word.first?.isLowercase == false
		}
	}
}
