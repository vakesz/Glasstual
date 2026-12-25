// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// A bot's line offers its pack in the transcript's context menu, and the
/// request goes to the transcript's own connection.
@MainActor
@Suite("Transcript XDCC menu")
struct TranscriptXDCCMenuTests {
	private func row(_ text: String, from nickname: String = "Bot", type: ChatLineKind = .privateMessage) -> TranscriptRow {
		var line = ChatLine()
		line.messageBody = text
		line.nickname = nickname
		line.lineType = type
		let context = TranscriptRenderContext()
		let request = TranscriptRenderRequest(line: ChatLineSnapshot(line, in: context), context: context)
		return TranscriptController.renderJob(request).transcriptLine
	}

	@Test("A redacted offer has no pack")
	func redactedOfferCarriesNothing() {
		var offer = row("#12  5x [1.2G] Some.File.mkv")
		#expect(offer.xdccPack != nil)

		offer.redact(placeholder: "deleted")

		#expect(offer.xdccPack == nil)
	}

	@Test("A listing line or an announcement carries its pack", arguments: [
		ChatLineKind.privateMessage, .action, .notice,
	])
	func packIsRecognised(type: ChatLineKind) {
		#expect(row("#12  5x [1.2G] Some.File.mkv", type: type).xdccPack?.pack == 12)
		#expect(row("Get it: /msg Other xdcc send #3", from: "announcer", type: type).xdccPack?.bot == "Other")
	}

	@Test("Other line types and ordinary text carry nothing", arguments: [
		ChatLineKind.topic, .join, .debug, .dccFileTransfer,
	])
	func otherLinesCarryNothing(type: ChatLineKind) {
		#expect(row("#12  5x [1.2G] Some.File.mkv", type: type).xdccPack == nil)
		#expect(row("we are #1 at this").xdccPack == nil)
	}

	@Test("The menu names the pack and bot, and offers nothing while logged out")
	func menuItems() throws {
		var requested: [(XDCCPackReference, Bool)] = []
		var sink = TranscriptCommandSink()
		sink.requestXDCCPack = { _, pack, info in requested.append((pack, info)) }
		let menu = TranscriptContextMenu(sink: sink, imageActions: TranscriptImageActions { _ in }, requestDeletion: { _ in })
		let session = TestServerSession()
		let pack = XDCCPackReference(bot: "Bot", pack: 12, filename: "file.mkv")

		#expect(menu.xdccItems(for: pack, session: session).isEmpty)
		#expect(menu.xdccItems(for: nil, session: session).isEmpty)

		session.markAsLoggedIn()
		let items = menu.xdccItems(for: pack, session: session).filter { $0.isSeparatorItem == false }
		#expect(items.map(\.title) == [
			String(localized: .Transcript.requestPackFromBot("12", "Bot")),
			String(localized: .Transcript.getPackInfo),
		])

		for item in items {
			let action = try #require(item.action)
			_ = (item.target as? NSObject)?.perform(action, with: item)
		}
		#expect(requested.map(\.0.pack) == [12, 12])
		#expect(requested.map(\.1) == [false, true])
	}
}
