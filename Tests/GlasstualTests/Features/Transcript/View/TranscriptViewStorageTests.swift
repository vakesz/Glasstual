// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/** What the transcript keeps, and where.

 The view splices lines into the text storage instead of rewriting it, so the
 record of where each line's characters are has to survive an append, a trim and
 a prepend. These tests read that record through what it produces: the document
 an edited view holds, checked against the one a full rebuild of the same lines
 produces, and the ranges `jump(to:)` resolves against it. */
@MainActor
@Suite("Transcript view storage")
struct TranscriptViewStorageTests: TranscriptViewFixture {
	@Test("Both selection endpoints follow body text across markers, theme headers and prefix trimming")
	func selectionEndpointsSurviveRestylingAndTrim() throws {
		let themeStore = TestAppServices.host.theme
		let previousTheme = themeStore.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		let copyOnSelect = SettingsKeys.Messages.copyOnSelect.value
		defer {
			themeStore.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
			SettingsKeys.Messages.copyOnSelect.value = copyOnSelect
		}
		SettingsKeys.Messages.copyOnSelect.value = false
		let view = makeTranscriptView(bufferLimit: 3)
		view.appendLines([
			transcriptLine("before"),
			transcriptLine("first e\u{0301}"),
			transcriptLine("last \u{1F600}"),
		])
		let text = try textView(of: view)
		let start = (text.string as NSString).range(of: "first").location
		let end = NSMaxRange((text.string as NSString).range(of: "last \u{1F600}"))
		text.setSelectedRange(NSRange(location: start, length: end - start))
		view.setUnreadMarker(.line("first e\u{0301}"))
		var theme = previousTheme
		theme.timestampFormat = "%Y-%m-%d %H:%M:%S"
		theme.nicknameFormat = "[%n]"
		#expect(themeStore.apply(theme))
		view.applyTheme()
		view.appendLines([transcriptLine("after")])
		let selection = (text.string as NSString).substring(with: text.selectedRange())
		#expect(selection.hasPrefix("first e\u{0301}"))
		#expect(selection.hasSuffix("last \u{1F600}"))
		#expect(!selection.contains("before"))
		#expect(!selection.contains("after"))
		#expect(selection.contains("[alice]"))
	}

	@Test("An edit batch keeps a row's reactions and one selection through multiple row refreshes")
	func batchedRefreshKeepsSelectionAndReactions() throws {
		let copyOnSelect = SettingsKeys.Messages.copyOnSelect.value
		defer { SettingsKeys.Messages.copyOnSelect.value = copyOnSelect }
		SettingsKeys.Messages.copyOnSelect.value = false
		let view = makeTranscriptView()
		var first = transcriptLine("selected body")
		first.reactions = ["+1": ["alice"]]
		view.appendLines([first, transcriptLine("last")])
		let text = try textView(of: view)
		text.setSelectedRange((text.string as NSString).range(of: "selected body"))
		view.performEditingBatch {
			view.setUnreadMarker(.line(first.lineNumber))
			view.updateReactions(["+1": ["alice", "bob"]], messageIdentifier: "id-selected body")
			view.updateDelivery(TranscriptDeliveryUpdate(
				lineNumber: first.lineNumber, state: .delivered, messageIdentifier: nil, reason: nil
			))
		}
		#expect((text.string as NSString).substring(with: text.selectedRange()) == "selected body")
		#expect(view.displayedLines.first?.reactions == ["+1": ["alice", "bob"]])
	}

	@Test("Prepend reports only adjacent accepted rows and does not spend capacity on duplicates")
	func prependReportsAcceptedRows() {
		let view = makeTranscriptView(bufferLimit: 1)
		let newest = transcriptLine("newest")
		view.appendLines([newest])
		let accepted = view.prependLines([transcriptLine("older"), newest])
		#expect(accepted == ["older"])
		#expect(view.displayedBounds.oldest == "older")
		#expect(view.displayedBounds.newest == "newest")
		#expect(view.displayedBounds.count == 2)
		#expect(view.prependLines([transcriptLine("older")]).isEmpty)
	}

	@Test("Capacity keeps only the adjacent part of a page without advancing past refused rows")
	func prependAtCapacityRetainsAdjacentRows() {
		let limit = TranscriptBufferLimits.validLimits.upperBound
		let view = makeTranscriptView(bufferLimit: limit)
		view.removeFromSuperview()
		view.appendLines((0 ..< limit - 1).map(message))
		#expect(view.prependLines([transcriptLine("oldest"), transcriptLine("adjacent")]) == ["adjacent"])
		#expect(view.displayedBounds.remainingCapacity == 0)
		#expect(view.displayedBounds.oldest == "adjacent")
		#expect(view.displayedBounds.newest == "message \(limit - 2)")
		#expect(view.prependLines([transcriptLine("oldest")]).isEmpty)
		#expect(!view.jump(to: "oldest"))
	}

	@Test("Refreshing a line reuses its decoded image and attachment")
	func attachmentIsCachedAcrossRefreshes() throws {
		let view = makeTranscriptView()
		view.appendLines([transcriptLine("image")])
		let bitmap = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
			hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		))
		let data = try #require(bitmap.representation(using: .png, properties: [:]))
		try view.addInlineImage(TranscriptInlineImage(
			lineNumber: "image", linkIdentifier: "link", sourceURL: #require(URL(string: "https://example.com/image")),
			imageData: data
		))
		let storage = try #require(textView(of: view).textStorage)
		func attachment() throws -> NSTextAttachment {
			var attachment: NSTextAttachment?
			storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
				if let value = value as? NSTextAttachment {
					attachment = value
				}
			}
			return try #require(attachment)
		}
		let original = try attachment()
		view.updateReactions(["+1": ["bob"]], messageIdentifier: "id-image")
		view.applyTheme()
		view.setUnreadMarker(.latest)
		#expect(try attachment() === original)
		#expect(try attachment().image === original.image)
	}

	/** A reload that has to be retried re-sends lines the document already
	 shows. Prepending has always refused a line it already holds; appending
	 drew it a second time, so the reader read the same message twice. */
	@Test("Appending a line the document already holds changes nothing")
	func appendingRefusesLinesAlreadyOnScreen() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 20)
		let lines = (0 ..< 4).map(message)

		transcriptView.appendLines(lines)
		transcriptView.appendLines(lines)
		transcriptView.appendLines(Array(lines[2 ..< 4]) + [message(4)])

		#expect(transcriptView.displayedLines.map(\.lineNumber) == (0 ..< 5).map { "message \($0)" })
		#expect(try document(of: transcriptView) == rebuiltDocument(of: (0 ..< 5).map(message)))
	}

	@Test("Lowering the buffer limit trims the oldest lines when the batch ends")
	func bufferLimitTrimsOldestLines() {
		let transcriptView = makeTranscriptView(bufferLimit: 5)
		transcriptView.appendLines((0 ..< 4).map(message))
		transcriptView.setBufferLimit(2)
		#expect(transcriptView.displayedLines.map(\.lineNumber) == ["message 2", "message 3"])
		#expect(transcriptView.textView.string.contains("message 1") == false)
	}

	/** What a busy channel at its buffer limit costs TextKit per line.

	 The trim at the top and the lines appended at the bottom are separate
	 storage edits: TextKit processes an edit as the span from its first changed
	 character to its last, so one edit holding both fixed attributes over, and
	 invalidated the layout of, the whole document. And the trim runs in steps:
	 a deletion at the top shifts the range of every paragraph TextKit holds, so
	 trimming one line per batch cost a pass over the transcript per batch.
	 During a burst those two were most of the main thread. */
	@Test("Appending past the buffer limit trims in steps and processes only the characters it changed")
	func appendingAtTheLimitBoundsTextKitWork() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 200)
		transcriptView.appendLines((0 ..< 200).map(message))
		let storage = try #require(textView(of: transcriptView).textStorage)
		let lineLength = storage.length / 200
		let recorder = StorageEditRecorder()
		storage.delegate = recorder
		defer { storage.delegate = nil }

		for index in 200 ..< 300 {
			transcriptView.appendLines([message(index)])
		}

		let trims = recorder.edits.filter { $0.changeInLength < 0 }
		#expect(trims.count <= 4)
		#expect(trims.isEmpty == false)
		#expect(recorder.edits.count == 100 + trims.count)
		#expect(recorder.edits.allSatisfy { $0.range.length <= 2 * lineLength })
		#expect(transcriptView.displayedLines.count <= 200 + 200 / 8)
		#expect(transcriptView.displayedBounds.newest == "message 299")
	}

	@Test("A batch that repeats a line within itself draws it once")
	func appendingRefusesRepeatsWithinOneBatch() {
		let transcriptView = makeTranscriptView(bufferLimit: 20)
		transcriptView.appendLines([message(0), message(1), message(0)])
		#expect(transcriptView.displayedLines.map(\.lineNumber) == ["message 0", "message 1"])
	}

	/// The document a view holding exactly `lines` would draw, rendered in one
	/// pass rather than spliced together.
	private func rebuiltDocument(of lines: [TranscriptRow]) throws -> String {
		let reference = makeTranscriptView()
		reference.replaceLines(lines)
		return try document(of: reference)
	}

	@Test("Appending uses the storage end after UTF-16 edits, trimming and clearing")
	func appendAfterVariableLengthEditsMatchesRebuild() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 3)
		let first = transcriptLine("first \u{1F600}")
		var changed = transcriptLine("changed e\u{0301}")
		let last = transcriptLine("last")
		transcriptView.appendLines([first, changed])
		transcriptView.updateDelivery(TranscriptDeliveryUpdate(
			lineNumber: changed.lineNumber, state: .failed, messageIdentifier: nil, reason: "longer reason"
		))
		changed.deliveryState = .failed
		changed.deliveryFailureReason = "longer reason"
		transcriptView.prependLines([transcriptLine("older")])
		transcriptView.appendLines([last, transcriptLine("newest")])
		#expect(try document(of: transcriptView) == rebuiltDocument(of: [first, changed, last, transcriptLine("newest")]))

		transcriptView.clearLines()
		transcriptView.appendLines([last])
		#expect(try document(of: transcriptView) == rebuiltDocument(of: [last]))
	}

	@Test("Lines are found by their identifiers after the oldest ones were trimmed")
	func lookupsAfterATrim() {
		let transcriptView = makeTranscriptView(bufferLimit: 2)
		var reply = transcriptLine("reply")
		reply.replyToMessageIdentifier = "id-message 1"
		transcriptView.appendLines([message(0), message(1)])
		transcriptView.appendLines([reply])

		#expect(transcriptView.displayedLines.map(\.lineNumber) == ["message 1", "reply"])
		#expect(transcriptView.replyToMessageIdentifier(forLineNumber: "reply") == "id-message 1")
		#expect(transcriptView.firstDisplayedLineNumber(forMessageIdentifier: "id-message 1") == "message 1")
		#expect(transcriptView.firstDisplayedLineNumber(matching: "reply") == "reply")
		#expect(transcriptView.firstDisplayedLineNumber(forMessageIdentifier: "id-message 0") == nil)
		#expect(transcriptView.firstDisplayedLineNumber(matching: "message 0") == nil)
	}

	/// The bubble is drawn behind the whole message, so a run's explicit IRC
	/// colour still shows on top of it.
	@Test("A bubble stands behind the message, below IRC colors")
	func bubbleBackgroundPreservesExplicitColors() throws {
		let controller = TestAppServices.host.theme
		let previousTheme = controller.theme
		let previousData = SettingsKeys.Theme.transcriptTheme.value
		defer {
			controller.apply(previousTheme)
			SettingsKeys.Theme.transcriptTheme.value = previousData
		}
		#expect(controller.apply(.bubbles))
		let transcriptView = makeTranscriptView()
		var line = transcriptLine("plain colored highlighted")
		line.body.runs = [
			TranscriptTextRun(text: "plain "),
			TranscriptTextRun(text: "colored ", background: .palette(4)),
			TranscriptTextRun(text: "highlighted", traits: .highlighted, background: .palette(4)),
		]
		transcriptView.appendLines([line])
		let storage = try #require(textView(of: transcriptView).textStorage)
		for (text, expected) in [
			("plain", nil),
			("colored", NSColor.formatterColors[4]),
			("highlighted", NSColor.formatterColors[4]),
		] as [(String, NSColor?)] {
			let range = (storage.string as NSString).range(of: text)
			#expect(storage
				.attribute(.backgroundColor, at: range.location, effectiveRange: nil) as? NSColor == expected)
			#expect(storage.attribute(.transcriptBubble, at: range.location, effectiveRange: nil) as? TranscriptShapeStyle
				== TranscriptShapeStyle(fill: controller.resolved(controller.theme.palette.bubbleIncoming), stroke: nil))
		}
	}

	@Test("Trimming drops the oldest lines and keeps the newest addressable")
	func trimmingDropsOnlyTheOldest() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 5)

		transcriptView.appendLines((0 ..< 8).map(message))

		#expect(try document(of: transcriptView) == rebuiltDocument(of: (3 ..< 8).map(message)))
		#expect(transcriptView.jump(to: "message 7"))
		#expect(transcriptView.jump(to: "message 3"))
		#expect(transcriptView.jump(to: "message 2") == false)
	}

	@Test("A line's characters follow it through an append, a trim and a prepend")
	func theDocumentSurvivesEveryKindOfEdit() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 6)

		transcriptView.appendLines((0 ..< 8).map(message))
		transcriptView.prependLines((0 ..< 3).map { transcriptLine("older \($0)") })
		transcriptView.appendLines([transcriptLine("newest")])

		/* Six live lines, widened by the three older ones, then slid by one when
		 the newest arrived: the oldest of the prepended block is what goes. */
		let expected = [transcriptLine("older 1"), transcriptLine("older 2")]
			+ (2 ..< 8).map(message)
			+ [transcriptLine("newest")]
		#expect(try document(of: transcriptView) == rebuiltDocument(of: expected))
		#expect(transcriptView.jump(to: "newest"))
		#expect(transcriptView.jump(to: "older 1"))
		#expect(transcriptView.jump(to: "older 0") == false)
	}

	/// A range that no longer matched its line would scroll to the wrong place;
	/// the order the targets appear in is what says the ranges still line up.
	@Test("Jump targets stay in document order after the buffer has been edited")
	func jumpTargetsStayInDocumentOrder() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 120)
		transcriptView.appendLines((0 ..< 100).map(message))
		transcriptView.prependLines((0 ..< 10).map { transcriptLine("older \($0)") })
		transcriptView.layoutSubtreeIfNeeded()

		func scrollOffset(after lineNumber: String) throws -> CGFloat {
			#expect(transcriptView.jump(to: lineNumber))
			let scrollView = try #require(textView(of: transcriptView).enclosingScrollView)
			return scrollView.contentView.bounds.origin.y
		}

		let top = try scrollOffset(after: "older 0")
		let bottom = try scrollOffset(after: "message 99")
		let middle = try scrollOffset(after: "message 50")

		#expect(top < middle)
		#expect(middle < bottom)
	}

	@Test("A delivery receipt redraws its own line and leaves the rest alone")
	func aDeliveryReceiptTouchesOneLineOnly() throws {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 4).map(message))

		transcriptView.updateDelivery(TranscriptDeliveryUpdate(
			lineNumber: "message 1",
			state: .failed,
			messageIdentifier: nil,
			reason: "no such nick"
		))

		var expected = (0 ..< 4).map(message)
		expected[1].deliveryState = .failed
		expected[1].deliveryFailureReason = "no such nick"
		#expect(try document(of: transcriptView) == rebuiltDocument(of: expected))
	}

	@Test("A reaction is drawn on the line it names and nowhere else")
	func aReactionIsDrawnOnItsOwnLine() throws {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 3).map(message))

		transcriptView.updateReactions(["👍": ["bob", "carol"]], messageIdentifier: "id-message 2")

		var expected = (0 ..< 3).map(message)
		expected[2].reactions = ["👍": ["bob", "carol"]]
		#expect(try document(of: transcriptView) == rebuiltDocument(of: expected))
		#expect(try visibleTranscriptText(textView(of: transcriptView).attributedString()).contains("👍\u{00A0}2"))
	}

	/// An image whose line has already been trimmed has nothing to be drawn on,
	/// and keeping its bytes would hold a whole download alive for nothing.
	@Test("An image that arrives after its line was trimmed is dropped")
	func aLateInlineImageIsDropped() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 2)
		transcriptView.appendLines((0 ..< 4).map(message))
		let before = try document(of: transcriptView)

		let url = try #require(URL(string: "https://example.com/cat.png"))
		transcriptView.addInlineImage(TranscriptInlineImage(
			lineNumber: "message 0",
			linkIdentifier: "link-1",
			sourceURL: url,
			imageData: Data([0x00])
		))

		#expect(try document(of: transcriptView) == before)
		#expect(try document(of: transcriptView) == rebuiltDocument(of: (2 ..< 4).map(message)))
	}
}

/// Records each edit the text storage processes, as TextKit sees it.
@MainActor
private final class StorageEditRecorder: NSObject, NSTextStorageDelegate {
	struct Edit {
		let range: NSRange
		let changeInLength: Int
	}

	private(set) var edits: [Edit] = []

	func textStorage(
		_: NSTextStorage,
		didProcessEditing editedMask: NSTextStorageEditActions,
		range editedRange: NSRange,
		changeInLength delta: Int
	) {
		guard editedMask.contains(.editedCharacters) else { return }
		edits.append(Edit(range: editedRange, changeInLength: delta))
	}
}
