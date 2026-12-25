// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// What must not reach the drafts file, by whatever way it comes to be in a
/// conversation whose drafts are kept.
@MainActor
@Suite("Input draft secrecy", .serialized)
struct InputDraftSecrecyTests {
	/// Where text is typed that is stored nowhere.
	enum Place: CaseIterable {
		case service, server, console, directChat

		@MainActor func item(in fixture: InputDraftsFixture) throws -> ChatItem {
			let session = fixture.session
			let item: ChatItem? = switch self {
			case .service: session.findConversationOrCreate("NickServ", isDirect: true)
			case .server: session
			case .console: session.findConversationOrCreate("Console", isConsole: true)
			case .directChat: session.findConversationOrCreate("Alice", as: .directChat)
			}
			fixture.window.sidebar.rebuildNow()
			return try #require(item)
		}
	}

	private static let secret = "identify hunter2"

	private func type(_ text: String, in fixture: InputDraftsFixture) {
		fixture.field.insertText(text, replacementRange: NSRange(location: fixture.field.string.utf16.count, length: 0))
	}

	private func erase(in fixture: InputDraftsFixture) {
		fixture.field.insertText("", replacementRange: NSRange(location: 0, length: fixture.field.string.utf16.count))
	}

	private func pressUp(in fixture: InputDraftsFixture) {
		fixture.window.inputHistoryUp(NSEvent())
	}

	@Test("What was sent to a service and brought back with Up in a channel is not stored")
	func sentToAService() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let service = try Place.service.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(service)
			fixture.field.stringValue = Self.secret
			fixture.window.textEntered()
			fixture.window.select(fixture.channel)
			pressUp(in: fixture)
			#expect(fixture.field.stringValue == Self.secret)
			type("!", in: fixture)
		}

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("Text carried from where nothing is stored stays unstored when it is edited", arguments: Place.allCases)
	func carriedAndEdited(place: Place) async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let item = try place.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(item)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue == Self.secret)
			type("!", in: fixture)
		}

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("Text carried from where nothing is stored stays unstored in a reply", arguments: Place.allCases)
	func carriedIntoAReply(place: Place) async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let item = try place.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(item)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			fixture.field.beginReply(toMessageIdentifier: "id", nickname: "Bob", excerpt: nil)
			fixture.window.select(fixture.other)
		}
		#expect(fixture.window.inputDrafts.waitingDraft(in: fixture.channel.uniqueIdentifier)?.text.string == Self.secret)

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("Text carried from where nothing is stored stays unstored when history is split", arguments: Place.allCases)
	func claimed(place: Place) async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let item = try place.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(item)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			fixture.window.inputDrafts.claimField(for: fixture.channel.uniqueIdentifier)
		}

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("A command to a service is not stored after its slash is erased")
	func commandWithoutItsSlash() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		type("/msg NickServ identify hunter2", in: fixture)
		fixture.field.insertText("", replacementRange: NSRange(location: 0, length: 14))
		#expect(fixture.field.stringValue == Self.secret)

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("Text that joins an unstorable draft is not stored either")
	func joined() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let service = try Place.service.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(service)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			fixture.window.inputDrafts.append("https://example.org", to: fixture.channel.uniqueIdentifier)
			#expect(fixture.field.stringValue == Self.secret + " https://example.org")
			fixture.window.inputDrafts.putAway(in: fixture.channel.uniqueIdentifier)
			fixture.window.inputDrafts.append("more", to: fixture.other.uniqueIdentifier)
			type("hello", in: fixture)
			fixture.window.inputDrafts.putAway(in: fixture.channel.uniqueIdentifier)
		}

		await fixture.quit()

		#expect(await fixture.stored() == [fixture.other.uniqueIdentifier: "more"])
	}

	@Test("What waits for a service is not stored after the service's conversation is renamed")
	func renamed() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let service = try #require(try Place.service.item(in: fixture) as? Conversation)
		withHistoryPerSelection(true) {
			fixture.window.select(service)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
		}

		service.name = "Alice"

		let draft = try #require(fixture.window.inputDrafts.waitingDraft(in: service.uniqueIdentifier))
		#expect(draft.text.string == Self.secret)
		#expect(DraftEligibility.mayStore(draft, in: service) == false)
	}

	@Test("New text is stored once the field was emptied, and Undo brings the refusal back with the old")
	func emptied() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let service = try Place.service.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.select(service)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			erase(in: fixture)
			#expect(fixture.window.inputDrafts.fieldText.isNeverStored == false)
			fixture.field.undoManager?.undo()
			#expect(fixture.field.stringValue == Self.secret)
			#expect(fixture.window.inputDrafts.fieldText.isNeverStored)
			erase(in: fixture)
			type("hello", in: fixture)
		}

		await fixture.quit()

		#expect(await fixture.stored() == [fixture.channel.uniqueIdentifier: "hello"])
	}

	@Test("A draft that takes the place of unstorable text is still stored")
	func replaced() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let service = try Place.service.item(in: fixture)
		withHistoryPerSelection(false) {
			fixture.window.inputDrafts.append("hello", to: fixture.channel.uniqueIdentifier)
			fixture.window.select(service)
			fixture.field.stringValue = Self.secret
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue == "hello")
		}

		await fixture.quit()

		#expect(await fixture.stored() == [fixture.channel.uniqueIdentifier: "hello"])
	}

	// MARK: - Private replies

	@Test("Neither a private reply nor its text is stored, open or waiting", arguments: [false, true])
	func privateReply(isWaiting: Bool) async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		fixture.field.beginPrivateReply(to: "Alice", messageIdentifier: "id", excerpt: "quoted")
		type("between us", in: fixture)
		if isWaiting {
			fixture.window.select(fixture.other)
		}

		await fixture.relaunch(opening: fixture.channel)

		#expect(fixture.field.stringValue.isEmpty)
		#expect(fixture.field.reply == nil)
		#expect(await fixture.stored().isEmpty)
	}

	@Test("A sent private reply brought back with Up is not stored")
	func sentPrivateReply() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		fixture.window.select(fixture.channel)
		fixture.field.beginPrivateReply(to: "Alice", messageIdentifier: nil, excerpt: nil)
		type("between us", in: fixture)
		fixture.window.inputHistory.add(fixture.window.inputDrafts.fieldText)
		fixture.field.cancelReply()
		erase(in: fixture)
		pressUp(in: fixture)
		#expect(fixture.field.stringValue == "between us")

		await fixture.quit()

		#expect(await fixture.stored().isEmpty)
	}

	@Test("An open and a waiting private reply follow a change of nickname, on their connection only")
	func nicknameChange() async throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		await fixture.launch()
		let drafts = try #require(fixture.window.inputDrafts)
		for conversation in [fixture.channel, fixture.other] {
			fixture.window.select(conversation)
			fixture.field.beginPrivateReply(to: "Alice", messageIdentifier: "id", excerpt: "quoted")
			type("between us", in: fixture)
		}
		let another = TestServerSession(configDictionary: ["nickname": "me", "username": "me"], nicknamePassword: nil)
		defer { another.stopAllTimers() }

		ServerSessionNicknameChanged(subject: another, oldNickname: "Alice", newNickname: "Mallory").post()
		ServerSessionNicknameChanged(subject: fixture.session, oldNickname: "Bob", newNickname: "Mallory").post()
		#expect(fixture.field.reply?.privateRecipient == "Alice")
		#expect(drafts.waitingDraft(in: fixture.channel.uniqueIdentifier)?.reply?.privateRecipient == "Alice")

		ServerSessionNicknameChanged(subject: fixture.session, oldNickname: "ALICE", newNickname: "Alice_away").post()

		let followed = InputReply.privately(to: "Alice_away", messageIdentifier: "id", excerpt: "quoted")
		#expect(fixture.field.reply == followed)
		#expect(fixture.field.stringValue == "between us")
		#expect(drafts.waitingDraft(in: fixture.channel.uniqueIdentifier)?.reply == followed)
	}
}
