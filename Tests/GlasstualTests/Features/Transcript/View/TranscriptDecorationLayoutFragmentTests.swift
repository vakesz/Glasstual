// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// The decorations a row's layout fragment draws: reaction capsules, the
/// tint of a mentioning row and the hairlines beside a marker's caption.
@MainActor
@Suite("Transcript decoration layout fragment")
struct TranscriptDecorationLayoutFragmentTests {
	/// The view, and what it answers to: the view holds its controller and the
	/// controller its session weakly, so the caller keeps them alive.
	private func makeTranscriptView(reader: String = "ada") -> (TranscriptView, (TranscriptController, ServerSession)) {
		let session = ServerSession(config: ServerConfig())
		session.userNickname = reader
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let controller = TranscriptController(item: session, in: window, settings: AppServices.transcriptSettings)
		let view = controller.ensureBackingView()
		view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
		window.contentView = view
		view.setBufferLimit(100)
		view.layoutSubtreeIfNeeded()
		return (view, (controller, session))
	}

	private func row(
		_ text: String,
		reactions: [String: [String]] = [:],
		markers: [TranscriptMarker] = [],
		isHighlight: Bool = false
	) -> TranscriptRow {
		TranscriptRow(
			lineNumber: UUID().uuidString,
			receivedAt: Date(),
			nickname: "marlow",
			memberType: .normal,
			lineType: .privateMessage,
			messageIdentifier: "message-\(text)",
			replyToMessageIdentifier: nil,
			deliveryState: .none,
			deliveryFailureReason: nil,
			reactions: reactions,
			markers: markers,
			body: TranscriptBody(
				plainText: text,
				runs: [TranscriptTextRun(text: text, traits: isHighlight ? .highlighted : [])],
				isHighlight: isHighlight
			)
		)
	}

	private func fragment(at location: Int, in view: TranscriptView) throws -> NSTextLayoutFragment {
		let layoutManager = try #require(view.textView.textLayoutManager)
		let start = try #require(layoutManager.location(layoutManager.documentRange.location, offsetBy: location))
		layoutManager.ensureLayout(for: NSTextRange(location: start))
		return try #require(layoutManager.textLayoutFragment(for: start))
	}

	@Test("A reaction chip is a capsule, accented where the reader reacted")
	func reactionChipsAreCapsules() throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([row("thanks", reactions: ["❤️": ["bob"], "👍": ["ADA", "bob"]])])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString

		let others = text.range(of: "❤️").location
		let mine = text.range(of: "👍").location
		try #require(others != NSNotFound && mine != NSNotFound)
		let othersStyle = try #require(storage.attribute(.transcriptPill, at: others, effectiveRange: nil) as? TranscriptPillStyle)
		let mineStyle = try #require(storage.attribute(.transcriptPill, at: mine, effectiveRange: nil) as? TranscriptPillStyle)
		#expect(othersStyle.stroke == nil)
		#expect(mineStyle.stroke != nil)
		#expect(mineStyle.fill != othersStyle.fill)
		/* The capsule replaces the rectangle a run background draws. */
		#expect(storage.attribute(.backgroundColor, at: others, effectiveRange: nil) == nil)

		let spokenMine = storage.attribute(.accessibilityCustomText, at: mine, effectiveRange: nil) as? [String]
		#expect(spokenMine == [String(localized: .Transcript.reactionAccessibilityIncludingYou("👍", arg2: 2))])
		let spokenOthers = storage.attribute(.accessibilityCustomText, at: others, effectiveRange: nil) as? [String]
		#expect(spokenOthers == [String(localized: .Transcript.reactionAccessibility("❤️", arg2: 1))])

		let decorated = try #require(fragment(at: others, in: view) as? TranscriptDecorationLayoutFragment)
		let capsules = decorated.pillRects()
		#expect(capsules.count == 2)
		#expect(capsules.allSatisfy { $0.0.width > 0 && $0.0.height > 0 })
	}

	@Test("A chip's padding stays off the pasteboard")
	func chipPaddingIsNotCopied() throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([row("thanks", reactions: ["❤️": ["bob"]])])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString
		let padding = text.range(of: "\u{202F}").location
		try #require(padding != NSNotFound)

		#expect(storage.attribute(.transcriptPadding, at: padding, effectiveRange: nil) as? Bool == true)
	}

	@Test("A mentioning row stands on the highlight across its whole width")
	func mentioningRowIsTinted() throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([row("plain"), row("ada: look", isHighlight: true)])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString
		let mention = text.range(of: "ada: look").location
		let plain = text.range(of: "plain").location

		let tint = storage.attribute(.transcriptRowTint, at: mention, effectiveRange: nil) as? NSColor
		#expect(tint == AppServices.theme.resolved(AppServices.theme.theme.palette.highlightBackground))
		#expect(storage.attribute(.transcriptRowTint, at: plain, effectiveRange: nil) == nil)
		#expect(storage.attribute(.backgroundColor, at: mention, effectiveRange: nil) == nil)
		let decorated = try #require(fragment(at: mention, in: view) as? TranscriptDecorationLayoutFragment)
		#expect(decorated.rowTint != nil)
		#expect(try (fragment(at: plain, in: view) is TranscriptDecorationLayoutFragment) == false)
	}

	@Test("A divider's hairlines flank its caption", arguments: [
		TranscriptMarker.unread("Unread messages"), .currentSession("Current Session"),
	])
	func dividerFlanksCaption(marker: TranscriptMarker) throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([row("before"), row("after", markers: [marker])])
		let storage = try #require(view.textView.textStorage)
		let caption = switch marker {
		case let .unread(value), let .currentSession(value), let .date(value): value
		}
		let location = (storage.string as NSString).range(of: caption).location
		try #require(location != NSNotFound)

		let decorated = try #require(fragment(at: location, in: view) as? TranscriptDecorationLayoutFragment)
		let rules = decorated.ruleRects()
		#expect(rules.count == 2)
		if rules.count == 2 {
			#expect(rules[0].maxX < rules[1].minX)
			#expect(rules[0].midY == rules[1].midY)
		}
	}

	@Test("The printed copy draws the same decorations, and printing keeps them")
	func printedCopyIsDecorated() throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([
			row("plain"),
			row("marked", markers: [.unread("Unread messages")]),
			row("ada: look", isHighlight: true),
			row("thanks", reactions: ["👍": ["bob"]]),
		])
		view.appendLines([row(String(repeating: "a long line wraps ", count: 12))] + (0 ..< 80).map { row("filler line \($0)") })
		let printInfo = try #require(NSPrintInfo.shared.copy() as? NSPrintInfo)
		let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
		defer { try? FileManager.default.removeItem(at: file) }
		printInfo.jobDisposition = .save
		printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
		let printView = view.makePrintView(for: printInfo)
		#expect(printView.frame.width == printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin)
		let operation = NSPrintOperation(view: printView, printInfo: printInfo)
		operation.showsPrintPanel = false
		operation.showsProgressPanel = false

		#expect(operation.run())

		let document = try #require(CGPDFDocument(file as CFURL))
		#expect(document.numberOfPages > 1)
		let layoutManager = try #require(printView.textLayoutManager, "Printing moved the copy to TextKit 1")
		let text = printView.string as NSString
		for (caption, isDecorated) in [
			("plain", false), ("Unread messages", true), ("ada: look", true), ("👍", true), ("filler line 79", false),
		] {
			let location = text.range(of: caption).location
			try #require(location != NSNotFound)
			let start = try #require(layoutManager.location(layoutManager.documentRange.location, offsetBy: location))
			let fragment = try #require(layoutManager.textLayoutFragment(for: start))
			#expect(fragment is TranscriptDecorationLayoutFragment == isDecorated, "\(caption)")
		}
	}

	@Test("The unread and session dividers differ in colour")
	func dividersDifferInColour() throws {
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([
			row("one", markers: [.currentSession("Current Session")]),
			row("two", markers: [.unread("Unread messages")]),
		])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString
		let session = storage.attribute(
			.foregroundColor, at: text.range(of: "Current Session").location, effectiveRange: nil
		) as? NSColor
		let unread = storage.attribute(
			.foregroundColor, at: text.range(of: "Unread messages").location, effectiveRange: nil
		) as? NSColor
		let palette = AppServices.theme.theme.palette
		#expect(unread == AppServices.theme.resolved(palette.unreadMarker))
		#expect(session == AppServices.theme.resolved(palette.timestampText))
	}
}
