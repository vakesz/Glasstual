// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
@testable import Glasstual
import SwiftUI
import Testing

/// The bindings and fields the panes hand to their controls read and write the
/// key store.
@MainActor
@Suite("Settings pane bindings")
struct SettingsBindingTests {
	private let settings = ObservableSettings.shared

	// MARK: - Bindings

	@Test("Writing through a binding writes the key")
	func bindingRoundTrip() {
		let key = SettingsKeys.Connection.confirmQuit
		defer { key.reset() }

		let binding = settings.binding(for: key)
		let original = binding.wrappedValue
		binding.wrappedValue = original == false
		#expect(key.value == (original == false))
		#expect(binding.wrappedValue == key.value)
	}

	@Test("A binding leaves the stored value alone when the key refuses the new one")
	func bindingIgnoresRefusedValue() {
		let key = SettingsKeys.Commands.kickMessage
		defer { key.reset() }

		key.value = "Goodbye"
		settings.binding(for: key).wrappedValue = String(repeating: "a", count: 1025)
		#expect(key.value == "Goodbye")
	}

	/// The write itself announces what the key it wrote obliges, so a control
	/// has nothing to name and nothing to forget.
	@Test("A write through a binding announces the reload its key obliges")
	func bindingAnnouncesTheReloadItsKeyObliges() {
		let key = SettingsKeys.Logging.logHighlights
		defer { key.reset() }

		let subscriptions = NotificationSubscriptions()
		var announced: [SettingsReloadAction] = []
		subscriptions.observeSynchronously(SettingsReloadRequest.self) { announced.append($0.action) }
		defer { subscriptions.cancelAll() }

		let binding = settings.binding(for: key)
		binding.wrappedValue = key.value == false

		#expect(announced == [.highlightLogging])
		#expect(key.value == binding.wrappedValue)
	}

	/** The tidy-up pass sorts the stored keyword list and drops the entries that
	 match nothing, including the blank row the reader is typing into. It is the
	 settings session's to ask for when it closes, so a write must not carry it. */
	@Test("Editing a keyword list does not ask for the pass that rewrites it")
	func keywordWriteDoesNotAskForTheTidyUp() {
		let key = SettingsKeys.Highlights.matchKeywords
		defer { key.reset() }

		let subscriptions = NotificationSubscriptions()
		var announced: [SettingsReloadAction] = []
		subscriptions.observeSynchronously(SettingsReloadRequest.self) { announced.append($0.action) }
		defer { subscriptions.cancelAll() }

		settings[key] = [HighlightKeyword(string: "  "), HighlightKeyword(string: "beta")]

		#expect(announced.isEmpty)
		#expect(settings[key].map(\.string) == ["  ", "beta"])
	}

	/// Restoring a key to its default is a change like any other.
	@Test("Resetting a key announces the same reload a write to it would")
	func resetAnnouncesTheSameReload() {
		let key = UserListModeBadge.normalOperator.settingsKey
		defer { key.reset() }

		let subscriptions = NotificationSubscriptions()
		var announced: [SettingsReloadAction] = []
		subscriptions.observeSynchronously(SettingsReloadRequest.self) { announced.append($0.action) }
		defer { subscriptions.cancelAll() }

		settings.reset(key)

		#expect(announced == [[.memberList, .memberListUserBadges]])
	}

	/** Declared here rather than borrowed from the shipping catalogue: the
	 inverted binding is what is under test, and a `.standard`-storage key such
	 as `SettingsKeys.Internals.appSleepDisabled` would write the developer's own
	 defaults domain, which the test scheme does not redirect. */
	private static let scratchInversionKey = SettingsKey(
		"Tests -> Pane Bindings -> Inverted",
		default: false,
		traits: [.unregistered, .uncatalogued]
	)

	@Test("An inverted binding stores the opposite of what it shows")
	func invertedBinding() {
		let key = Self.scratchInversionKey
		defer { key.reset() }

		key.reset()

		let binding = settings.invertedBinding(for: key)
		binding.wrappedValue = true
		#expect(key.value == false)
		binding.wrappedValue = false
		#expect(key.value == true)

		/* A fresh binding reads the same way round as the one that wrote. */
		#expect(settings.invertedBinding(for: key).wrappedValue == false)
	}

	/// The switch another setting has made irrelevant reads as off and refuses
	/// the write, so a disabled row cannot leave a value behind it.
	@Test("A gated binding reads as off and writes nothing while its gate is closed")
	func gatedBinding() {
		let key = SettingsKeys.Messages.showInlineMedia
		defer { key.reset() }

		key.value = true
		#expect(settings.binding(for: key).gated(by: false).wrappedValue == false)
		#expect(settings.binding(for: key).gated(by: true).wrappedValue)

		settings.binding(for: key).gated(by: false).wrappedValue = false
		#expect(key.value)

		settings.binding(for: key).gated(by: true).wrappedValue = false
		#expect(key.value == false)
	}

	/** The Settings slider is a `Double`, so a stored count has to survive that
	 round trip and be renderable at the far end of it: `Int(Double(UInt.max))`
	 traps, which is why the label never converts to an `Int`. */
	@Test("The away-tracking limit stays inside what the slider can render")
	func awayTrackingLimitSurvivesTheSliderRoundTrip() {
		let key = SettingsKeys.Appearance.trackUserAwayStatusMaximumChannelSize
		defer { key.reset() }

		#expect(SettingsKeys.coerce(.integer(Int(Int32.max)), forKey: key.name) != nil)
		#expect(SettingsKeys.coerce(.integer(Int(Int32.max) + 1), forKey: key.name) == nil)

		key.value = UInt(Int32.max)
		let rendered = settings.sliderBinding(for: key).wrappedValue
		#expect(Int(exactly: rendered.rounded()) == Int(Int32.max))
		#expect(
			rendered.rounded().formatted(.number.precision(.fractionLength(0)))
				== Int(Int32.max).formatted(.number)
		)

		// A stored count past the bound still has to be readable.
		GlasstualUserDefaults.container.set(NSNumber(value: UInt.max), forKey: key.name)
		let stored = settings.sliderBinding(for: key).wrappedValue
		#expect(stored.rounded().formatted(.number.precision(.fractionLength(0))).isEmpty == false)
	}

	@Test("A slider binding rounds onto the stored integer")
	func sliderBindingStoresIntegers() {
		let key = SettingsKeys.Appearance.trackUserAwayStatusMaximumChannelSize
		defer { key.reset() }

		settings.sliderBinding(for: key).wrappedValue = 279.6
		#expect(key.value == 280)
	}

	@Test("A colour well that has never been used reads as clear")
	func storedColorBindingStartsUnset() {
		let key = SettingsKeys.Badges.sidebarUnreadHighlight
		defer { key.reset() }

		key.reset()
		#expect(settings.storedColorBinding(for: key).wrappedValue == .clear)

		settings.storedColorBinding(for: key).wrappedValue = Color(nsColor: .systemBlue)
		#expect(settings[stored: key] != nil)
	}

	// MARK: - Text fields

	@Test("A text field refuses text that is too long or carries a control character", arguments: [
		String(repeating: "a", count: 1025), "Goodbye\nQUIT", "Goodbye\r", "Bell\u{7}",
	])
	func textFieldRefusesWhatCannotBeSent(_ text: String) {
		let key = SettingsKeys.Commands.kickMessage
		defer { key.reset() }

		key.value = "Goodbye"
		let field = settings.textField(for: key)
		#expect(field.write(text) == false)
		#expect(key.value == "Goodbye")
		#expect(message(field, text) == String(localized: .Settings.textTooLongOrInvalid))
	}

	@Test("A text field accepts the longest text and joined emoji", arguments: [
		String(repeating: "a", count: 1024), "Bye 👩‍💻",
	])
	func textFieldAcceptsWhatCanBeSent(_ text: String) {
		let key = SettingsKeys.Commands.kickMessage
		defer { key.reset() }

		#expect(settings.textField(for: key).write(text))
		#expect(key.value == text)
	}

	/// Not a shipping key, because those live in the standard domain.
	private static let scratchSchemesKey = SettingsKey(
		"Tests -> Pane Bindings -> Schemes",
		default: ["irc"],
		traits: [.unregistered, .uncatalogued],
		validation: { $0.allSatisfy(SettingsKeys.LinkSchemes.isValidScheme) }
	)

	@Test("A link type field stores each scheme once, in lower case, without its ending")
	func schemeFieldNormalises() {
		let key = Self.scratchSchemesKey
		defer { key.reset() }

		let field = settings.schemeField(for: key)
		#expect(field.write(" IRC://, sftp:, irc , magnet,"))
		#expect(key.value == ["irc", "sftp", "magnet"])
		#expect(field.text() == "irc, sftp, magnet")

		settings.reset(key)
		#expect(field.text() == "irc")
	}

	@Test("One bad link type refuses the whole entry")
	func schemeFieldRefusesBadScheme() {
		let key = Self.scratchSchemesKey
		defer { key.reset() }

		let field = settings.schemeField(for: key)
		#expect(field.write("sftp, java script") == false)
		#expect(key.value == ["irc"])
		#expect(message(field, "sftp, java script") == String(localized: .Settings.linkTypesRejected))
	}

	// MARK: - Number fields

	/** The bounds the field enforces are the key's own, so an imported file
	 obeys the same ones. A count outside them leaves the saved value alone
	 rather than being silently clamped to the nearest legal one. */
	@Test("A number field holds counts to the bounds the key declares")
	func numberFieldEnforcesDeclaredBounds() {
		let key = SettingsKeys.Logging.scrollbackSaveLimit
		defer { key.reset() }

		let field = settings.numberField(for: key)
		#expect(field.write("20000"))
		#expect(key.value == 20000)
		#expect(field.write("1") == false)
		#expect(key.value == 20000)
		#expect(field.write("999999") == false)
		#expect(key.value == 20000)
		#expect(field.write("-7") == false)
		#expect(key.value == 20000)
		#expect(SettingsKeys.Logging.scrollbackSaveRange == 100 ... 50000)
	}

	@Test("A refused number says whether it is no number or out of range")
	func numberRejectionNamesTheReason() {
		let count = settings.numberField(for: SettingsKeys.Logging.scrollbackSaveLimit)
		let port = settings.portField(
			for: SettingsKeys.FileTransfers.portRangeStart, limitedBy: SettingsKeys.FileTransfers.portRangeEnd
		)
		let outside = String(localized: .SettingsTransfer.valueOutsideAllowedRange)
		let notANumber = String(localized: .SettingsTransfer.enterAValidWholeNumber)

		for field in [count, port] {
			#expect(message(field, "99999999999999999999999") == outside)
			#expect(message(field, "-7") == outside)
			#expect(message(field, "ten") == notANumber)
			#expect(message(field, "1.5") == notANumber)
			#expect(message(field, "") == notANumber)
		}
	}

	/// The store normalises what it accepts, so reading back something other
	/// than the typed text is not a refusal.
	@Test("A number entry the store normalises is not reported as rejected", arguments: ["0200", "+200", " 200"])
	func normalisedNumberEntryIsAccepted(_ input: String) {
		let key = SettingsKeys.Logging.scrollbackSaveLimit
		let original = key.storedValue
		defer { key.storedValue = original }

		let field = settings.numberField(for: key)
		var draft = SettingsFieldDraft()
		draft.edit(input)
		draft.commit(to: field)
		#expect(draft.wasRejected == false)
		#expect(field.text() == "200")
	}

	@Test("Zero survives in the fields where it means 'no limit'")
	func numberFieldAllowsZero() {
		let key = SettingsKeys.Logging.scrollbackVisibleLimit
		defer { key.reset() }

		let field = settings.numberField(for: key)
		#expect(field.write("0"))
		#expect(key.value == 0)
		#expect(field.write("50") == false)
		#expect(key.value == 0)
		#expect(field.write("15001") == false)
		#expect(key.value == 0)
		#expect(field.write("5000"))
		#expect(key.value == 5000)
		#expect(SettingsKeys.Logging.scrollbackVisibleRange == 100 ... 15000)
	}

	@Test("Number drafts commit only on explicit completion and report what the store refused")
	func transientNumberEditing() {
		var committed = "15000"
		let key = SettingsKeys.Logging.scrollbackSaveLimit
		let field = SettingsFieldValue(text: { committed }, write: { text in
			guard let value = UInt(text),
			      let plist = value.settingObject.flatMap(PropertyListValue.init(propertyList:)),
			      key.coerce(plist) != nil
			else { return false }
			committed = String(value)
			return true
		})
		var draft = SettingsFieldDraft()
		for input in ["", "1", "12", "123"] {
			draft.edit(input)
			#expect(committed == "15000")
			#expect(draft.displayed(committed) == input)
		}
		draft.commit(to: field)
		#expect(committed == "123")
		#expect(draft.wasRejected == false)
		#expect(draft.displayed(committed) == "123")
		draft.edit("-4")
		draft.commit(to: field)
		#expect(committed == "123")
		#expect(draft.wasRejected)
	}

	/** The bounds a Settings field enforces are the key's own, so an imported
	 file cannot write a value the field would have refused. */
	@Test("Numeric declarations carry the bounds their fields enforce")
	func numericDeclarationConstraints() {
		#expect(SettingsKeys.Logging.scrollbackSaveLimit.coerce(100) != nil)
		#expect(SettingsKeys.Logging.scrollbackSaveLimit.coerce(50000) != nil)
		#expect(SettingsKeys.Logging.scrollbackSaveLimit.coerce(99) == nil)
		#expect(SettingsKeys.Logging.scrollbackSaveLimit.coerce(50001) == nil)
		#expect(SettingsKeys.Logging.scrollbackSaveLimit.coerce(0) == nil)
		#expect(SettingsKeys.Logging.scrollbackVisibleLimit.coerce(0) != nil)
		#expect(SettingsKeys.Logging.scrollbackVisibleLimit.coerce(50) == nil)
		#expect(SettingsKeys.Logging.scrollbackVisibleLimit.coerce(15000) != nil)
		#expect(SettingsKeys.Logging.scrollbackVisibleLimit.coerce(15001) == nil)
		#expect(SettingsKeys.Connection.autojoinDelayAfterIdentification.coerce(-1) == nil)
		#expect(SettingsKeys.FileTransfers.portRangeStart.coerce(1024) != nil)
		#expect(SettingsKeys.FileTransfers.portRangeStart.coerce(1023) == nil)
		#expect(SettingsKeys.FileTransfers.portRangeStart.coerce(0) == nil)
		#expect(SettingsKeys.FileTransfers.portRangeEnd.coerce(65535) != nil)
		#expect(SettingsKeys.FileTransfers.portRangeStart.isValid(
			5000,
			in: [SettingsKeys.FileTransfers.portRangeEnd.name: 4000]
		) == false)
		#expect(SettingsKeys.FileTransfers.portRangeEnd.isValid(
			4000,
			in: [SettingsKeys.FileTransfers.portRangeStart.name: 5000]
		) == false)
	}

	// MARK: - Port fields

	private struct PortMove: CustomTestStringConvertible {
		let range: ClosedRange<UInt16>
		let movesStart: Bool
		let entry: UInt16
		let expected: ClosedRange<UInt16>

		var testDescription: String {
			"\(range) with \(movesStart ? "start" : "end") \(entry)"
		}
	}

	@Test("A port past the other end moves the whole range, inside the allowed ports", arguments: [
		PortMove(range: 1115 ... 1130, movesStart: true, entry: 5000, expected: 5000 ... 5015),
		PortMove(range: 5000 ... 5015, movesStart: false, entry: 2000, expected: 1985 ... 2000),
		PortMove(range: 2000 ... 3000, movesStart: true, entry: 65000, expected: 65000 ... 65535),
		PortMove(range: 2000 ... 3000, movesStart: false, entry: 1500, expected: 1024 ... 1500),
		PortMove(range: 2000 ... 3000, movesStart: true, entry: 2500, expected: 2500 ... 3000),
	])
	private func portFieldsMoveTogether(_ move: PortMove) {
		let start = SettingsKeys.FileTransfers.portRangeStart
		let end = SettingsKeys.FileTransfers.portRangeEnd
		defer {
			start.reset()
			end.reset()
		}

		start.value = move.range.lowerBound
		end.value = move.range.upperBound

		let field = move.movesStart
			? settings.portField(for: start, limitedBy: end)
			: settings.portField(for: end, limitedBy: start)
		#expect(field.write(String(move.entry)))
		#expect(start.value == move.expected.lowerBound)
		#expect(end.value == move.expected.upperBound)
	}

	/// A sandboxed process cannot bind a privileged port at all, so the low end
	/// is a bound the field and an import both refuse to cross.
	@Test("The port fields refuse privileged and out-of-range ports")
	func portFieldsRefusePrivilegedPorts() {
		let start = SettingsKeys.FileTransfers.portRangeStart
		let end = SettingsKeys.FileTransfers.portRangeEnd
		defer {
			start.reset()
			end.reset()
		}

		start.value = 2000
		end.value = 65535

		#expect(settings.portField(for: start, limitedBy: end).write("80") == false)
		#expect(start.value == 2000)
		#expect(settings.portField(for: start, limitedBy: end).write("1024"))
		#expect(start.value == 1024)
		#expect(settings.portField(for: end, limitedBy: start).write("70000") == false)
		#expect(end.value == 65535)
		#expect(SettingsKeys.FileTransfers.portRange == 1024 ... 65535)
	}

	/// What the field shows under itself after refusing `text`.
	private func message(_ field: SettingsFieldValue, _ text: String) -> String? {
		field.rejection(text).map { String(localized: $0) }
	}
}
