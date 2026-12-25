// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import SwiftUI
import Testing

/// Windows are made the way a restored one is, which puts nothing on screen.
@MainActor
@Suite("Session window presenter")
struct SessionWindowPresenterTests {
	private final class SheetOwner: ChannelScoped {
		let sessionId: String?
		let channelId: String?

		init(sessionId: String?, channelId: String? = nil) {
			self.sessionId = sessionId
			self.channelId = channelId
		}
	}

	private final class Fixture {
		let removed = TestServerSession()
		let kept = TestServerSession()
		let sheets = MainWindowSheetModel()
		let addressBooks: AddressBookWindowSessions
		let serverProperties: ServerPropertiesWindows
		var isTerminating = false

		init() {
			let sessions = [removed, kept]
			/* The installed scenes: only they know the windows' identifiers, and
			 dismissing a window that is not on screen does nothing. */
			let scenes = TestAppServices.host.scenes
			let restore: @MainActor (String) -> ServerSession? = { identifier in
				sessions.first { $0.uniqueIdentifier == identifier }
			}
			addressBooks = AddressBookWindowSessions(scenes: scenes, restore: restore)
			serverProperties = ServerPropertiesWindows(
				scenes: scenes, dependencies: { .host }, restore: restore, save: { _, _ in }
			)
			self.scenes = scenes
			for session in sessions {
				_ = addressBooks.book(for: session.uniqueIdentifier)
				_ = serverProperties.editor(forWindow: session.uniqueIdentifier)
			}
		}

		private let scenes: ApplicationScenes

		private(set) lazy var presenter = SessionWindowPresenter(
			mainWindowSheets: { [sheets] in sheets },
			maskList: ChannelMaskListWindow(scenes: scenes),
			addressBooks: addressBooks,
			serverProperties: serverProperties,
			applicationIsTerminating: { [weak self] in self?.isTerminating == true }
		)

		func present(_ owner: SheetOwner) {
			sheets.presentSheet(MainWindowSheet(owner: owner, content: EmptyView()) {})
		}
	}

	@Test("Server Properties opens at the pane that was asked for")
	func opensAtAPane() throws {
		let fixture = Fixture()
		let editor = try #require(fixture.serverProperties.editor(forWindow: fixture.kept.uniqueIdentifier))

		fixture.serverProperties.open(for: fixture.kept, at: .identity)
		#expect(editor.model.selection == .identity)
		fixture.serverProperties.open(for: fixture.kept)
		#expect(editor.model.selection == .identity)

		fixture.presenter.closeSheets(for: fixture.kept)
	}

	@Test("A connection that goes away closes its own windows and sheets, and no other's")
	func closesOnlyItsOwn() throws {
		let fixture = Fixture()
		// Asking for a closed window's book again makes another one.
		let removed = try #require(fixture.addressBooks.book(for: fixture.removed.uniqueIdentifier))
		let kept = try #require(fixture.addressBooks.book(for: fixture.kept.uniqueIdentifier))
		let owner = SheetOwner(sessionId: fixture.removed.uniqueIdentifier)
		fixture.present(owner)

		fixture.presenter.closeSheets(for: fixture.kept)
		#expect(fixture.sheets.presentedSheet?.owner === owner)
		#expect(fixture.addressBooks.book(for: fixture.kept.uniqueIdentifier) !== kept)
		#expect(fixture.addressBooks.book(for: fixture.removed.uniqueIdentifier) === removed)

		fixture.presenter.closeSheets(for: fixture.removed)
		#expect(fixture.sheets.presentedSheet == nil)
		#expect(fixture.addressBooks.book(for: fixture.removed.uniqueIdentifier) !== removed)
	}

	@Test("Server Properties closes with its connection, except while the application quits", arguments: [false, true])
	func serverPropertiesStayOpenWhileQuitting(isTerminating: Bool) throws {
		let fixture = Fixture()
		fixture.isTerminating = isTerminating
		let identifier = fixture.removed.uniqueIdentifier
		let editor = try #require(fixture.serverProperties.editor(forWindow: identifier))

		fixture.presenter.closeSheets(for: fixture.removed)

		let current = fixture.serverProperties.editor(forWindow: identifier)
		#expect((current === editor) == isTerminating)
	}

	@Test("A conversation that goes away closes its sheet, and not a sheet about another one")
	func conversationSheets() {
		let fixture = Fixture()
		let owner = SheetOwner(sessionId: fixture.kept.uniqueIdentifier, channelId: "channel")
		fixture.present(owner)

		fixture.presenter.closeSheets(forConversationId: "other")
		#expect(fixture.sheets.presentedSheet?.owner === owner)

		fixture.presenter.closeSheets(forConversationId: "channel")
		#expect(fixture.sheets.presentedSheet == nil)
	}

	@Test("A reply for an access list nobody has open is left for the transcript")
	func unclaimedMaskListReplies() {
		let fixture = Fixture()

		#expect(fixture.presenter.maskListEntryReceived(
			for: fixture.kept, inChannelNamed: "#channel", modeSymbol: "b", mask: "*!*@*", setBy: nil, creationDate: nil
		) == false)
		#expect(fixture.presenter.maskListFinished(for: fixture.kept, inChannelNamed: "#channel", modeSymbol: "b") == false)
		#expect(fixture.presenter.maskListChangeRefused(
			for: fixture.kept, inChannelNamed: "#channel", numeric: 482, text: "Refused"
		) == false)
	}
}
