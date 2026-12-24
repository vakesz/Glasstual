// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

nonisolated enum TranscriptMediaRetirement: CaseIterable, Sendable {
	case trim, clear, replacement
}

@MainActor
private final class TranscriptMediaFixture {
	let session: ServerSession
	let window: MainWindow
	let controller: TranscriptController
	let view: TranscriptView
	let budget = InlineImageBudget()
	var line = ChatLine()

	init() {
		session = ServerSession(config: ServerConfig())
		window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		controller = TranscriptController(
			item: session, in: window,
			inlineImageLoader: InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self]),
			settings: AppServices.transcriptSettings
		)
		controller.historyPageFetcher = { _ in .page([]) }
		controller.loadsHistoryLazily = { false }
		view = controller.ensureBackingView()
		line.messageBody = "image"
		line.lineType = .privateMessage
	}

	func populate() async {
		await controller.drainRenderJobs()
		controller.print(line)
		await controller.drainRenderJobs()
	}

	func waitForWorker() async throws {
		try await Eventually.until(timeout: .seconds(5), "the inline media worker to go idle") {
			budget.activeCount == 0
		}
	}
}

@MainActor
@Suite("Controller inline-media ownership", .serialized)
struct TranscriptControllerInlineMediaTests {
	private func imageData() throws -> Data {
		let bitmap = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
			hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		))
		return try #require(bitmap.representation(using: .png, properties: [:]))
	}

	/// More links than one view may fetch at a time.
	@Test("A message with three image links draws all three")
	func everyLinkOfAMessageIsLoaded() async throws {
		let session = ServerSession(config: ServerConfig())
		var config = ConversationConfig(name: "#images")
		// Both halves, so the outcome does not depend on the app-wide setting.
		config.inlineMediaEnabled = true
		config.inlineMediaDisabled = false
		let channel = Conversation(config: config)
		channel.associatedSession = session
		channel.activate()
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		let budget = InlineImageBudget()
		let controller = TranscriptController(
			item: channel, in: window,
			inlineImageLoader: InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self]),
			settings: AppServices.transcriptSettings
		)
		defer { controller.tearDown(.permanentRemoval) }
		controller.historyPageFetcher = { _ in .page([]) }
		controller.loadsHistoryLazily = { false }
		let view = controller.ensureBackingView()
		await controller.drainRenderJobs()
		let urls = try (0 ..< 3).map { _ in
			try InlineImageTestProtocol.register(.init(headers: ["Content-Type": "image/png"], chunk: imageData()))
		}
		defer { urls.forEach(InlineImageTestProtocol.remove) }

		var line = ChatLine()
		line.lineType = .privateMessage
		line.messageBody = urls.map(\.absoluteString).joined(separator: " ")
		controller.print(line)
		await controller.drainRenderJobs()

		try await Eventually.until(timeout: .seconds(10), "the three previews") {
			view.document.inlineMedia[line.uniqueIdentifier]?.count == 3
		}
		#expect(budget.waitingCount == 0)
		#expect(budget.entryCount == 3)
	}

	@Test("Completed previews are released on trim, clear and replacement using the same row ID",
	      arguments: TranscriptMediaRetirement.allCases)
	func retiredPreviewReleasesBudget(retirement: TranscriptMediaRetirement) async throws {
		let fixture = TranscriptMediaFixture()
		defer { fixture.controller.tearDown(.permanentRemoval) }
		await fixture.populate()
		let url = try InlineImageTestProtocol.register(.init(
			headers: ["Content-Type": "image/png"],
			chunk: imageData()
		))
		defer { InlineImageTestProtocol.remove(url) }
		try #require(fixture.controller.processInlineMediaAtAddress(
			url.absoluteString, withUniqueIdentifier: "link", atLineNumber: fixture.line.uniqueIdentifier
		) != nil)
		try await fixture.waitForWorker()
		#expect(fixture.budget.entryCount == 1)
		#expect(fixture.budget.reservedByteCount > 0)
		fixture.view.applyTheme()
		#expect(fixture.budget.entryCount == 1)
		switch retirement {
		case .trim:
			fixture.view.setBufferLimit(1)
			fixture.controller.print(ChatLine())
			await fixture.controller.drainRenderJobs()
		case .clear: fixture.view.clearLines()
		case .replacement: fixture.view.replaceLines(fixture.view.displayedLines)
		}
		#expect(fixture.budget.entryCount == 0)
		#expect(fixture.budget.reservedByteCount == 0)
		let scroll = try #require(fixture.view.subviews.compactMap { $0 as? NSScrollView }.first)
		let text = try #require(scroll.documentView as? NSTextView)
		var attachments = 0
		text.textStorage?.enumerateAttribute(
			.attachment,
			in: NSRange(location: 0, length: (text.string as NSString).length)
		) { value, _, _ in
			if value != nil {
				attachments += 1
			}
		}
		#expect(attachments == 0)
	}

	@Test("A refused completion releases its token without removing the retained attachment")
	func refusedCompletionReleasesToken() async throws {
		let fixture = TranscriptMediaFixture()
		defer { fixture.controller.tearDown(.permanentRemoval) }
		await fixture.populate()
		let data = try imageData()
		let url = InlineImageTestProtocol.register(.init(headers: ["Content-Type": "image/png"], chunk: data))
		defer { InlineImageTestProtocol.remove(url) }
		#expect(fixture.view.addInlineImage(TranscriptInlineImage(
			lineNumber: fixture.line.uniqueIdentifier, linkIdentifier: "link", sourceURL: url, imageData: data
		)))
		try #require(fixture.controller.processInlineMediaAtAddress(
			url.absoluteString, withUniqueIdentifier: "link", atLineNumber: fixture.line.uniqueIdentifier
		) != nil)
		try await fixture.waitForWorker()
		#expect(fixture.budget.entryCount == 0)
		#expect(fixture.budget.reservedByteCount == 0)
		#expect(!fixture.view.addInlineImage(TranscriptInlineImage(
			lineNumber: fixture.line.uniqueIdentifier, linkIdentifier: "link", sourceURL: url, imageData: data
		)))
	}

	@Test("Clear retires active requests and an old token cannot cancel the replacement")
	func generationCancellationKeepsReplacementToken() async throws {
		let fixture = TranscriptMediaFixture()
		defer { fixture.controller.tearDown(.permanentRemoval) }
		await fixture.populate()
		let url = InlineImageTestProtocol.register(.init(hold: true))
		defer { InlineImageTestProtocol.remove(url) }
		let old = try #require(fixture.controller.processInlineMediaAtAddress(
			url.absoluteString, withUniqueIdentifier: "link", atLineNumber: fixture.line.uniqueIdentifier
		))
		#expect(fixture.budget.activeCount == 1)
		fixture.controller.clear()
		await fixture.controller.drainRenderJobs()
		try await fixture.waitForWorker()
		#expect(fixture.budget.entryCount == 0)
		await fixture.populate()
		let replacement = try #require(fixture.controller.processInlineMediaAtAddress(
			url.absoluteString, withUniqueIdentifier: "link", atLineNumber: fixture.line.uniqueIdentifier
		))
		#expect(replacement != old)
		fixture.controller.inlineImageLoader.cancelLoad(old)
		#expect(fixture.budget.activeCount == 1)
		fixture.controller.inlineImageLoader.cancelLoad(replacement)
		try await fixture.waitForWorker()
		#expect(fixture.budget.entryCount == 0)
	}
}
