// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Application termination")
struct ApplicationTerminationTests {
	@Test("Unsent text is taken from the window before the window is taken down")
	func unsentTextIsWrittenFirst() async throws {
		let folder = FileManager.default.temporaryDirectory
			.appendingPathComponent("ApplicationTerminationTests-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appendingPathComponent("Drafts.plist")
		let session = TestServerSession()
		defer { session.stopAllTimers() }
		let channel = try #require(session.findConversationOrCreate("#channel"))
		let chat = session.fixture.chatSession
		chat.sessions = [session]
		let services = TestAppServices.make(showing: chat)
		services.drafts = DraftStore(fileURL: file)
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: [.titled], backing: .buffered, defer: false, services: services
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.sidebar.rebuildNow()
		window.select(channel)
		window.inputDrafts.restore()
		window.inputTextField.stringValue = "half-typed"
		let delegate = ApplicationDelegate(services: services, registerSettings: {}, startFolderAccess: { true })

		delegate.termination.takeDown(window)
		#expect(window.selectedItem == nil)
		await delegate.termination.finishEarlyWrites()

		#expect(await DraftStore(fileURL: file).load().map(\.text) == ["half-typed"])
	}
}
