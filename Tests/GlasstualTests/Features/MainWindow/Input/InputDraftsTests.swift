// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Unsent text from one launch to the next.
@MainActor
@Suite("Input drafts", .serialized)
struct InputDraftsTests {
	@Test("Text comes back in the conversation it was typed in and in no other", arguments: [false, true])
	func textReturnsToItsConversation(historyIsPerSelection: Bool) async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		withHistoryPerSelection(historyIsPerSelection) {
			fixture.window.select(fixture.channel)
			fixture.field.stringValue = "half-typed"
			fixture.window.select(fixture.other)
			#expect(fixture.field.stringValue == (historyIsPerSelection ? "" : "half-typed"))
		}

		await fixture.relaunch(opening: fixture.other)

		#expect(fixture.field.stringValue.isEmpty)
		withHistoryPerSelection(historyIsPerSelection) {
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue == "half-typed")
		}
	}

	@Test("The conversation open at launch shows its draft at once, formatting included")
	func formattingReturns() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		let typed = NSMutableAttributedString(string: "bold\nstill bold\n\nred plain")
		typed.addAttribute(formatterKey(.boldAttributeName), value: true, range: NSRange(location: 0, length: 15))
		typed.addAttribute(formatterKey(.foregroundColorAttributeName), value: 4, range: NSRange(location: 17, length: 3))
		fixture.field.attributedStringValue = typed

		await fixture.relaunch(opening: fixture.channel)

		let returned = fixture.field.attributedStringValue
		#expect(returned.string == typed.string)
		#expect(returned.ircFormatterAttributeSet(inRange: .bold, range: NSRange(location: 5, length: 10)))
		#expect(returned.ircFormatterAttributeSet(inRange: .foregroundColor, range: NSRange(location: 17, length: 3)))
		#expect(returned.ircFormatterAttributeSet(inRange: .foregroundColor, range: NSRange(location: 21, length: 5)) == false)
	}

	@Test("Reading through conversations with drafts loses none of them")
	func browsingKeepsDrafts() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		withHistoryPerSelection(true) {
			fixture.window.select(fixture.channel)
			fixture.field.stringValue = "first"
			fixture.window.select(fixture.other)
			fixture.field.stringValue = "second"
		}

		await fixture.relaunch(opening: fixture.channel)
		withHistoryPerSelection(false) {
			#expect(fixture.field.stringValue == "first")
			fixture.window.select(fixture.other)
			#expect(fixture.field.stringValue == "second")
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue == "first")
		}
		await fixture.quit()

		#expect(await fixture.stored() == [
			fixture.channel.uniqueIdentifier: "first", fixture.other.uniqueIdentifier: "second",
		])
	}

	@Test("Text sent or erased is not there again")
	func sentTextIsForgotten() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "hello"

		await fixture.relaunch(opening: fixture.channel)
		#expect(fixture.field.stringValue == "hello")
		fixture.window.textEntered()
		await fixture.quit()

		#expect(FileManager.default.fileExists(atPath: fixture.file.path) == false)
	}

	@Test("A password replaces the stored draft of its conversation with nothing")
	func secretsAreNotStored() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "hello"
		await fixture.relaunch(opening: fixture.channel)
		fixture.field.stringValue = "/msg NickServ identify hunter2"

		await fixture.quit()

		#expect(FileManager.default.fileExists(atPath: fixture.file.path) == false)
	}

	@Test("Nothing typed at a server or in a conversation the next launch does not restore is stored")
	func unrestoredConversationsAreNotStored() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let person = try #require(fixture.session.findConversationOrCreate("Alice", isDirect: true))
		fixture.window.sidebar.rebuildNow()
		withHistoryPerSelection(true) {
			fixture.window.select(person)
			fixture.field.stringValue = "to Alice"
			fixture.window.select(fixture.session)
			fixture.field.stringValue = "WHOIS Alice"
		}

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("A draft is dropped with its conversation, and one filed under another connection is not taken")
	func unknownConversationsAreDropped() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await DraftStore(fileURL: fixture.file).save([
			StoredDraft(
				session: "another", conversation: fixture.channel.uniqueIdentifier, text: "elsewhere", reply: nil, edited: .now
			),
			StoredDraft(
				session: fixture.session.uniqueIdentifier, conversation: "gone", text: "closed", reply: nil, edited: .now
			),
			StoredDraft(
				session: fixture.session.uniqueIdentifier, conversation: fixture.other.uniqueIdentifier,
				text: "waiting", reply: nil, edited: .now
			),
		])
		fixture.window.select(fixture.channel)
		await fixture.launch()
		#expect(fixture.field.stringValue.isEmpty)
		#expect(fixture.window.inputDrafts.waitingDraft(in: fixture.other.uniqueIdentifier)?.text.string == "waiting")

		fixture.window.chatSession(
			fixture.session.fixture.chatSession, didRemoveConversation: fixture.other, on: fixture.session
		)
		await fixture.quit()

		#expect(FileManager.default.fileExists(atPath: fixture.file.path) == false)
	}

	@Test("Text typed before the file was read stays, and so does the draft in the file")
	func typingBeforeTheFileIsRead() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await DraftStore(fileURL: fixture.file).save([StoredDraft(
			session: fixture.session.uniqueIdentifier, conversation: fixture.channel.uniqueIdentifier, text: "in answer",
			reply: .init(identifier: "id", nickname: "Alice", excerpt: nil), edited: .now
		)])
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "hello all"

		await fixture.launch()

		#expect(fixture.field.stringValue == "hello all")
		#expect(fixture.field.reply == nil)
		withHistoryPerSelection(false) {
			fixture.window.select(fixture.other)
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue == "in answer")
			#expect(fixture.field.reply == .message(identifier: "id", nickname: "Alice", excerpt: nil))
			#expect(fixture.window.inputHistory.up(NSAttributedString(string: ""))?.string == "hello all")
		}
	}

	@Test("Turning the setting off deletes the file and leaves the text in the field")
	func settingOff() async throws {
		let fixture = try InputDraftsFixture()
		let setting = SettingsKeys.Input.keepsDrafts
		let previous = setting.storedValue
		defer {
			setting.storedValue = previous
			fixture.close()
		}
		await fixture.launch()
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "hello"
		fixture.window.settingsChanged(.inputDrafts)
		try await Eventually.untilResolved("the stored draft") { await fixture.stored().isEmpty == false }

		setting.value = false
		fixture.window.settingsChanged(.inputDrafts)
		try await Eventually.until("no file") { FileManager.default.fileExists(atPath: fixture.file.path) == false }

		#expect(fixture.field.stringValue == "hello")
		await fixture.quit()
		#expect(FileManager.default.fileExists(atPath: fixture.file.path) == false)
	}

	@Test("An edit is written while the application runs, not on every key")
	func writesWhileRunning() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		let clock = ManualTimerClock()
		defer { clock.finish() }
		let drafts = InputDrafts(
			window: fixture.window, store: DraftStore(fileURL: fixture.file), clock: clock.timerClock
		)
		drafts.restore()
		await drafts.restored()
		await clock.advance(by: 2)
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "h"
		drafts.fieldDidChange()
		await clock.advance(by: 1)
		fixture.field.stringValue = "hello"
		drafts.fieldDidChange()
		#expect(await fixture.stored().isEmpty)

		await clock.advance(by: 1)

		try await Eventually.untilResolved("the write") {
			await fixture.stored() == [fixture.channel.uniqueIdentifier: "hello"]
		}
	}

	@Test("Text added from code joins the open draft, and waits where the conversation is not open")
	func appending() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		withHistoryPerSelection(false) {
			fixture.window.select(fixture.channel)
			fixture.field.beginPrivateReply(to: "Alice", messageIdentifier: nil, excerpt: nil)
			fixture.field.stringValue = "look:"
			fixture.window.inputDrafts.append("https://example.org/a", to: fixture.channel.uniqueIdentifier)
			fixture.window.inputDrafts.append("https://example.org/b", to: fixture.other.uniqueIdentifier)
			#expect(fixture.field.stringValue == "look: https://example.org/a")
			#expect(fixture.field.reply?.privateRecipient == "Alice")

			fixture.window.select(fixture.other)
			#expect(fixture.field.stringValue == "https://example.org/b")
			#expect(fixture.field.reply == nil)
		}
	}
}
