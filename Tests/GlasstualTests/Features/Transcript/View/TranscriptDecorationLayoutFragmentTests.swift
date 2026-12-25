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
	private func makeTranscriptView(
		reader: String = "ada", commands: TranscriptCommandSink = TranscriptCommandSink()
	) -> (TranscriptView, (TranscriptController, ServerSession)) {
		let session = ServerSession(config: ServerConfig())
		session.userNickname = reader
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let controller = TranscriptController(item: session, in: window, commands: commands)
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
		let othersStyle = try #require(storage.attribute(.transcriptPill, at: others, effectiveRange: nil) as? TranscriptShapeStyle)
		let mineStyle = try #require(storage.attribute(.transcriptPill, at: mine, effectiveRange: nil) as? TranscriptShapeStyle)
		#expect(othersStyle.stroke == nil)
		#expect(mineStyle.stroke != nil)
		#expect(mineStyle.fill != othersStyle.fill)
		/* The capsule replaces the rectangle a run background draws. */
		#expect(storage.attribute(.backgroundColor, at: others, effectiveRange: nil) == nil)

		let spokenMine = storage.attribute(.accessibilityCustomText, at: mine, effectiveRange: nil) as? [String]
		#expect(spokenMine == [
			String(localized: .Transcript.reactionAccessibilityIncludingYou("👍", arg2: 2)),
			String(localized: .Transcript.removeYourReaction),
		])
		#expect(storage.attribute(.toolTip, at: mine, effectiveRange: nil) as? String
			== String(localized: .Transcript.removeYourReaction))
		#expect(storage.attribute(.toolTip, at: others, effectiveRange: nil) == nil)
		let mineTarget = storage.attribute(.transcriptReaction, at: mine, effectiveRange: nil) as? TranscriptReactionTarget
		let othersTarget = storage.attribute(.transcriptReaction, at: others, effectiveRange: nil) as? TranscriptReactionTarget
		#expect(mineTarget?.includesReader == true)
		#expect(othersTarget?.includesReader == false)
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
		let theme = TestAppServices.host.theme
		#expect(tint == theme.resolved(theme.theme.palette.highlightBackground))
		#expect(storage.attribute(.transcriptRowTint, at: plain, effectiveRange: nil) == nil)
		#expect(storage.attribute(.backgroundColor, at: mention, effectiveRange: nil) == nil)
		let decorated = try #require(fragment(at: mention, in: view) as? TranscriptDecorationLayoutFragment)
		#expect(decorated.rowTint != nil)
		#expect(try (fragment(at: plain, in: view) is TranscriptDecorationLayoutFragment) == false)
	}

	@Test("A bubble holds the message with its reactions on a line below; an event has none")
	func messagesStandInBubbles() throws {
		let store = TestAppServices.host.theme
		let previousTheme = store.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			store.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(store.apply(.bubbles))
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		var event = row("bob joined the channel")
		event.nickname = nil
		event.lineType = .join
		let wrapping = String(repeating: "a long line wraps ", count: 20)
		view.appendLines([row("short", reactions: ["👍": ["bob"]]), row(wrapping), event])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString

		let short = text.range(of: "short").location
		let decorated = try #require(fragment(at: short, in: view) as? TranscriptDecorationLayoutFragment)
		let bubble = try #require(decorated.bubbleRect())
		let chip = try #require(decorated.pillRects().first?.0)
		#expect(decorated.bubble == TranscriptShapeStyle(fill: store.resolved(store.theme.palette.bubbleIncoming), stroke: nil))
		#expect(decorated.textLineFragments.count == 2)
		#expect(bubble.contains(chip))
		#expect(chip.minY >= decorated.textLineFragments[0].typographicBounds.maxY - TranscriptDecorationLayoutFragment
			.pillVerticalPadding * 2)
		#expect(bubble.width < 100)
		#expect(decorated.renderingSurfaceBounds.contains(bubble))
		/* The name above it is on the plain ground. */
		let name = text.range(of: "marlow").location
		#expect(storage.attribute(.transcriptBubble, at: name, effectiveRange: nil) == nil)

		let long = try #require(fragment(at: text.range(of: "a long line").location, in: view)
			as? TranscriptDecorationLayoutFragment)
		let tall = try #require(long.bubbleRect())
		#expect(long.textLineFragments.count > 1)
		#expect(tall.height > bubble.height)
		#expect(tall.maxX + long.layoutFragmentFrame.minX <= view.textView.bounds.width)

		let joined = text.range(of: "bob joined").location
		#expect(try (fragment(at: joined, in: view) is TranscriptDecorationLayoutFragment) == false)
		#expect(text.substring(with: text.paragraphRange(for: NSRange(location: joined, length: 0))).contains(":"))
	}

	@Test("A click anywhere on a chip is a click on its reaction", arguments: [TranscriptTheme.bubbles, .lines])
	func chipIsClickedWhereItIsDrawn(theme: TranscriptTheme) throws {
		let store = TestAppServices.host.theme
		let previousTheme = store.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			store.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(store.apply(theme))
		var clicked: [String] = []
		var commands = TranscriptCommandSink()
		commands.react = { _ in clicked.append("others") }
		commands.withdrawReaction = { clicked.append($0.emoji) }
		let (view, owners) = makeTranscriptView(commands: commands)
		defer { withExtendedLifetime(owners) {} }
		view.appendLines([row("thanks", reactions: ["❤️": ["bob"], "👍": ["ada", "bob"]])])
		let text = try #require(view.textView.textStorage).string as NSString
		let decorated = try #require(fragment(at: text.range(of: "❤️").location, in: view)
			as? TranscriptDecorationLayoutFragment)
		let chips = decorated.pillRects().map(\.0)
		try #require(chips.count == 2)

		for (chip, expected) in zip(chips, ["others", "👍"]) {
			for fraction in [0.05, 0.3, 0.5, 0.7, 0.95] {
				clicked = []
				let origin = view.textView.textContainerOrigin
				let frame = decorated.layoutFragmentFrame
				view.textViewClicked(TranscriptClick(
					point: NSPoint(
						x: origin.x + frame.minX + chip.minX + chip.width * fraction,
						y: origin.y + frame.minY + chip.midY
					),
					clickCount: 1, modifiers: [], dragged: false
				))
				#expect(clicked == [expected], "\(fraction) of the way along")
			}
		}
	}

	@Test("The delivery mark is in the bubble's bottom right corner, clear of the words", arguments: [
		"short", String(repeating: "a long line wraps ", count: 20),
	])
	func deliveryMarkIsInTheCorner(message: String) throws {
		let store = TestAppServices.host.theme
		let previousTheme = store.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			store.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(store.apply(.bubbles))
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		var sent = row(message, reactions: ["👍": ["bob"]])
		sent.deliveryState = .delivered
		view.appendLines([sent])
		let text = try #require(view.textView.textStorage).string as NSString
		let decorated = try #require(fragment(at: text.range(of: message.prefix(5).description).location, in: view)
			as? TranscriptDecorationLayoutFragment)
		let bubble = try #require(decorated.bubbleRect())
		let mark = try #require(decorated.bubbleMark(in: bubble)).rect
		let chip = try #require(decorated.pillRects().first?.0)

		#expect(bubble.contains(mark))
		#expect(bubble.maxX - mark.maxX == TranscriptMetrics.bubblePadding.width)
		#expect(mark.minY >= decorated.textLineFragments[0].typographicBounds.midY)
		#expect(mark.intersects(chip) == false)
	}

	@Test("One bubble holds every line of a message, whichever way it reads", arguments: [
		"first line\n\nthird, rather longer line", "שלום לכולם וברוכים הבאים לערוץ", "hello שלום לכולם וברוכים הבאים",
	])
	func bubbleHoldsEveryLine(message: String) throws {
		let store = TestAppServices.host.theme
		let previousTheme = store.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			store.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(store.apply(.bubbles))
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		var failed = row(message, reactions: ["👍": ["bob"]])
		failed.deliveryState = .failed
		failed.deliveryFailureReason = "No"
		view.appendLines([failed])
		let storage = try #require(view.textView.textStorage)
		let text = storage.string as NSString
		let words = text.range(of: String(message.prefix(5)))
		let decorated = try #require(fragment(at: words.location, in: view) as? TranscriptDecorationLayoutFragment)
		let bubble = try #require(decorated.bubbleRect())
		let font = try #require(storage.attribute(.font, at: words.location, effectiveRange: nil) as? NSFont)
		let widest = try #require(message.split(separator: "\n").map {
			NSAttributedString(string: String($0), attributes: [.font: font]).size().width
		}.max())

		#expect(bubble.width >= widest)
		#expect(bubble.width < 400)
		#expect(decorated.pillRects().allSatisfy { bubble.contains($0.0) })
		let copied = view.textView.copyableText(in: NSRange(location: 0, length: text.length))
		#expect(copied.contains(TranscriptMetrics.lineSeparator) == false)
		#expect(copied.contains("\u{2060}") == false)
		#expect(copied.contains(message))
	}

	@Test("Messages one person sends in a row share one name and time, until something comes between them")
	func bubblesAreGrouped() throws {
		let store = TestAppServices.host.theme
		let previousTheme = store.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			store.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(store.apply(.bubbles))
		let (view, owners) = makeTranscriptView()
		defer { withExtendedLifetime(owners) {} }
		let start = Date()
		func said(_ text: String, by nickname: String = "marlow", after seconds: TimeInterval) -> TranscriptRow {
			var row = row(text)
			row.nickname = nickname
			row.receivedAt = start.addingTimeInterval(seconds)
			return row
		}
		func headers() -> [Bool] {
			view.document.lines.map { $0.continuesGroup == false }
		}
		view.appendLines([said("one", after: 0), said("two", after: 10)])
		view.appendLines([said("three", after: 20), said("four", by: "bob", after: 30), said("five", after: 40)])
		view.appendLines([said("much later", after: 40 + TranscriptMetrics.bubbleGroupInterval + 1)])
		#expect(headers() == [true, false, false, true, true, true])
		let text = try #require(view.textView.textStorage).string
		#expect(text.components(separatedBy: "marlow").count - 1 == 3)
		#expect(text.contains("marlow:") == false)

		/* A deleted message keeps its place in the group when all is redrawn. */
		view.redactMessage(withIdentifier: "message-two", placeholder: "Deleted")
		view.performEditingBatch { view.rebuild() }
		#expect(headers() == [true, false, false, true, true, true])

		/* Recovered history that lands in the middle splits the group. */
		view.insertRecoveredLines([said("between", by: "bob", after: 15)])
		#expect(headers() == [true, false, true, true, true, true, true])

		/* Lines name everybody on every line. */
		#expect(store.apply(.lines))
		view.performEditingBatch { view.rebuild() }
		#expect(headers().contains(false) == false)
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
}
