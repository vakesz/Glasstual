// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Observation
import Synchronization
import Testing

@MainActor
@Suite("Theme store")
struct ThemeStoreTests {
	/// Whether reading `read` registered a dependency that `change` invalidates.
	private func invalidates(_ read: () -> Void, when change: () -> Void) -> Bool {
		let fired = Mutex(false)
		withObservationTracking(read) {
			fired.withLock { $0 = true }
		}
		change()
		return fired.withLock { $0 }
	}

	/** The conversation background read the application's appearance, which
	 nothing observes, so the main window rebuilt the whole transcript to get
	 the background redrawn. */
	@Test("The background is observed through the appearance it resolves against")
	func backgroundFollowsAppearance() throws {
		let fixture = try SettingsTransferFixture()
		let source = ThemeAppearanceSource()
		let store = source.makeStore(fixture)
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}
		let light = store.backgroundColor

		let invalidated = invalidates {
			_ = store.backgroundColor
		} when: {
			source.appearance.isDark = true
			store.appearanceDidChange()
		}

		#expect(invalidated)
		#expect(store.backgroundColor == TranscriptTheme.lines.palette.background.resolved(
			isDark: true,
			increasesContrast: false
		))
		#expect(store.backgroundColor != light)
	}

	@Test("Increased contrast resolves the stronger colours")
	func contrastIsPartOfTheSnapshot() throws {
		let fixture = try SettingsTransferFixture()
		let source = ThemeAppearanceSource()
		let store = source.makeStore(fixture)
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}

		source.appearance.increasesContrast = true
		store.appearanceDidChange()

		let link = TranscriptTheme.lines.palette.link
		#expect(store.snapshot.increasesContrast)
		#expect(store.resolved(link) == link.resolved(isDark: false, increasesContrast: true))
	}

	/// The columns stand on the theme's chrome ground rather than on a
	/// material, so the store resolves it like any other role.
	@Test("The chrome ground resolves the palette's chrome role")
	func chromeFollowsTheme() throws {
		let fixture = try SettingsTransferFixture()
		let source = ThemeAppearanceSource()
		let store = source.makeStore(fixture)
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}

		#expect(store.chromeBackground == TranscriptTheme.lines.palette.chromeBackground.resolved(
			isDark: false,
			increasesContrast: false
		))
		source.appearance.isDark = true
		store.appearanceDidChange()
		#expect(store.chromeBackground == TranscriptTheme.lines.palette.chromeBackground.resolved(
			isDark: true,
			increasesContrast: false
		))
	}

	/// A theme document of the next format version, with a field and a value this
	/// build does not know and without one it needs.
	private func newerDocument() throws -> Data {
		let current = try PropertyListEncoder().encode(TranscriptTheme.bubbles)
		var document = try #require(PropertyListSerialization.propertyList(from: current, format: nil) as? [String: Any])
		document["formatVersion"] = TranscriptTheme.currentFormatVersion + 1
		document["glow"] = "soft"
		document.removeValue(forKey: "layout")
		return try PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0)
	}

	private func storedTheme(in fixture: SettingsTransferFixture) -> Data? {
		let key = SettingsKeys.Theme.transcriptTheme
		return fixture.stores.store(for: key).data(forKey: key.name)
	}

	private func store(_ data: Data, in fixture: SettingsTransferFixture) {
		let key = SettingsKeys.Theme.transcriptTheme
		fixture.stores.store(for: key).set(data, forKey: key.name)
	}

	@Test("A theme this build cannot read is archived as stored, and Settings follows the theme in use")
	func themeFallbackAndDerivedFont() throws {
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		var future = TranscriptTheme.lines
		future.formatVersion = TranscriptTheme.currentFormatVersion + 1
		let data = try PropertyListEncoder().encode(future)
		fixture.stores.set(.data(data), for: SettingsKeys.Theme.transcriptTheme)
		let controller = ThemeStore(stores: fixture.stores)
		controller.reload()
		#expect(controller.theme == .lines)
		#expect(storedTheme(in: fixture) == data)
		let roundTrip = try SettingsArchive.decode(SettingsArchive.snapshot(from: fixture.stores, sessions: []).encoded())
		#expect(roundTrip.values[SettingsKeys.Theme.transcriptTheme.name]?.data == data)
		let model = SettingsModel(themeStore: controller, fileTransfers: AppServices.fileTransfers)
		var replacement = TranscriptTheme.bubbles
		replacement.fontSize = 24
		replacement.fontName = "Menlo"
		#expect(controller.apply(replacement))
		#expect(model.transcriptTheme.fontName == "Menlo")
		#expect(model.transcriptTheme.fontSize == 24)
		model.updateTheme { $0.name = "Edited from Settings" }
		#expect(controller.theme.fontName == "Menlo")
		#expect(controller.theme.fontSize == 24)
		#expect(controller.theme.name == "Edited from Settings")
	}

	@Test("A theme from a newer version is kept as stored while edits live in memory")
	func newerThemeIsNotOverwritten() throws {
		let fixture = try SettingsTransferFixture()
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}
		let newer = try newerDocument()
		store(newer, in: fixture)
		let store = ThemeAppearanceSource().makeStore(fixture)
		#expect(store.theme == .lines)
		#expect(store.newerStoredVersion == TranscriptTheme.currentFormatVersion + 1)

		var edited = TranscriptTheme.lines
		edited.fontSize = 20
		#expect(store.apply(edited))
		#expect(store.theme == edited)
		#expect(storedTheme(in: fixture) == newer)

		store.reset()
		#expect(store.theme == .lines)
		#expect(storedTheme(in: fixture) == newer)

		try store.importTheme(from: PropertyListEncoder().encode(edited))
		#expect(store.theme == edited)
		#expect(storedTheme(in: fixture) == newer)
		#expect(store.newerStoredVersion != nil)
	}

	@Test("Replacing a newer theme stores the one in use, and later edits")
	func replacingNewerTheme() throws {
		let fixture = try SettingsTransferFixture()
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}
		try store(newerDocument(), in: fixture)
		let store = ThemeAppearanceSource().makeStore(fixture)
		var edited = TranscriptTheme.lines
		edited.fontSize = 20
		store.apply(edited)

		store.replaceNewerStoredTheme()
		#expect(store.newerStoredVersion == nil)
		#expect(try TranscriptTheme.decoded(from: #require(storedTheme(in: fixture))) == edited)

		store.reset(layout: .bubbles)
		#expect(try TranscriptTheme.decoded(from: #require(storedTheme(in: fixture))) == .bubbles)
	}

	@Test("An unreadable theme that is not newer is not kept")
	func unreadableThemeIsReplaced() throws {
		let fixture = try SettingsTransferFixture()
		defer {
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}
		store(Data("not a property list".utf8), in: fixture)
		let store = ThemeAppearanceSource().makeStore(fixture)
		#expect(store.newerStoredVersion == nil)
		#expect(store.apply(.bubbles))
		#expect(try TranscriptTheme.decoded(from: #require(storedTheme(in: fixture))) == .bubbles)
	}

	/// An announcement that is not news would rebuild every transcript.
	@Test("Only a moved appearance invalidates and announces")
	func unchangedAppearanceIsQuiet() throws {
		let fixture = try SettingsTransferFixture()
		let source = ThemeAppearanceSource()
		let store = source.makeStore(fixture)
		let announcements = Mutex(0)
		let token = NotificationCenter.default.addObserver(
			of: store,
			for: ThemeAppearanceChanged.self
		) { _ in
			announcements.withLock { $0 += 1 }
		}
		defer {
			NotificationCenter.default.removeObserver(token)
			fixture.cleanUp()
			AppServices.theme.appearanceDidChange()
		}

		let invalidated = invalidates({ _ = store.backgroundColor }, when: store.appearanceDidChange)
		#expect(invalidated == false)
		#expect(announcements.withLock { $0 } == 0)

		source.appearance.isDark = true
		store.appearanceDidChange()
		#expect(announcements.withLock { $0 } == 1)
	}
}
