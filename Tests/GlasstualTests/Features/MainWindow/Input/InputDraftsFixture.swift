// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Two channels in a window over a drafts file of its own. A launch here is a
/// window of its own over the same file and the same conversations.
@MainActor
final class InputDraftsFixture {
	let session: TestServerSession
	let channel: Conversation
	let other: Conversation
	let folder = FileManager.default.temporaryDirectory
		.appendingPathComponent("InputDraftsTests-\(UUID().uuidString)", isDirectory: true)
	private(set) var window: MainWindow
	private let services: AppServices

	var field: InputField {
		window.inputTextField
	}

	var file: URL {
		folder.appendingPathComponent("Drafts.plist")
	}

	init() throws {
		session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me"], nicknamePassword: nil
		)
		session.userNickname = "me"
		session.markAsLoggedIn()
		channel = try #require(session.findConversationOrCreate("#channel"))
		other = try #require(session.findConversationOrCreate("#other"))
		for conversation in [channel, other] {
			conversation.activate()
		}
		let chat = session.fixture.chatSession
		chat.sessions = [session]
		services = TestAppServices.make(showing: chat)
		services.drafts = DraftStore(fileURL: folder.appendingPathComponent("Drafts.plist"))
		window = Self.makeWindow(services)
	}

	private static func makeWindow(_ services: AppServices) -> MainWindow {
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: [.titled], backing: .buffered, defer: false, services: services
		)
		window.isReleasedWhenClosed = false
		window.sidebar.rebuildNow()
		return window
	}

	/// Quits, and launches again with `item` open.
	func relaunch(opening item: ChatItem) async {
		await quit()
		services.drafts = DraftStore(fileURL: file)
		window = Self.makeWindow(services)
		window.select(item)
		await launch()
	}

	/// Reads the file, as a launch does.
	func launch() async {
		window.inputDrafts.restore()
		await window.inputDrafts.restored()
	}

	func quit() async {
		await window.inputDrafts.finishForTermination()?.value
		window.close()
	}

	/// What the file holds, as conversation and text. A store deletes unfinished
	/// writes as it loads, so none is opened before there is a file.
	func stored() async -> [String: String] {
		guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
		let drafts = await DraftStore(fileURL: file).load()
		return Dictionary(uniqueKeysWithValues: drafts.map { ($0.conversation, $0.text) })
	}

	func close() {
		window.close()
		session.stopAllTimers()
		try? FileManager.default.removeItem(at: folder)
	}
}

/// Runs `body` with input history per selection, or shared.
///
/// The change is made and put back without a suspension in between, so no
/// other suite sees it.
@MainActor
func withHistoryPerSelection(_ isPerSelection: Bool, _ body: () -> Void) {
	let setting = SettingsKeys.Input.historyIsPerSelection
	let previous = setting.storedValue
	defer { setting.storedValue = previous }
	setting.value = isPerSelection
	body()
}
