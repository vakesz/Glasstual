// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// When the transcript stays at its end, and when it keeps the reader's place.
@MainActor
@Suite("Transcript following the end")
struct TranscriptViewFollowingTests: TranscriptViewFixture {
	/** Scrollback stays while the reader reads it, and goes once they leave.

	 Trimming used to take the oldest lines while the reader was scrolled back
	 through them, and to spend the allowance loading them had raised a little
	 faster with every message: the text moved under the reader, the viewport
	 slid into the range that fetches history, and a busy channel dropped and
	 fetched the same page again once per line. */
	@Test("Scrollback is not trimmed while the reader is reading it, and gives way when they return to the end")
	func scrollbackStaysWhileTheReaderIsReadingIt() {
		let transcriptView = makeTranscriptView(bufferLimit: 6)

		transcriptView.appendLines((0 ..< 8).map(message))
		#expect(transcriptView.displayedLines.count == 6)
		transcriptView.followsBottom = false
		transcriptView.prependLines((0 ..< 3).map { transcriptLine("older \($0)") })
		for index in 0 ..< 20 {
			transcriptView.appendLines([transcriptLine("while reading \(index)")])
		}
		#expect(transcriptView.displayedLines.count == 29)
		#expect(transcriptView.displayedBounds.oldest == "older 0")

		transcriptView.scrollToBottom()
		transcriptView.appendLines([transcriptLine("after returning")])
		#expect(transcriptView.displayedLines.count == 6)
		#expect(transcriptView.displayedLines.contains { $0.lineNumber.hasPrefix("older") } == false)
		#expect(transcriptView.displayedBounds.newest == "after returning")
	}

	@Test("History loaded while following the end is kept by the trim that follows it, and nothing older goes")
	func scrollbackLoadedWhileFollowingIsKept() {
		let transcriptView = makeTranscriptView(bufferLimit: 6)

		transcriptView.appendLines((0 ..< 6).map(message))
		transcriptView.prependLines((0 ..< 3).map { transcriptLine("older \($0)") })
		#expect(transcriptView.displayedLines.count == 9)
		for index in 0 ..< 5 {
			transcriptView.appendLines([transcriptLine("newer \(index)")])
		}
		/* One line in, one line out: the widened ceiling holds steady instead
		 of shrinking faster with each message. */
		#expect(transcriptView.displayedLines.count == 9)
	}

	@Test("A scroll the view makes to keep text in place is not taken for the reader scrolling up")
	func viewportAdjustmentIsRecordedAsTheReadersPlace() throws {
		let transcriptView = makeTranscriptView(bufferLimit: 1000)
		transcriptView.appendLines((0 ..< 200).map(message))
		transcriptView.layoutSubtreeIfNeeded()
		let clip = try #require(textView(of: transcriptView).enclosingScrollView?.contentView)
		transcriptView.followsBottom = false

		transcriptView.prependLines((0 ..< 50).map { transcriptLine("older \($0)") })

		#expect(transcriptView.lastVisibleTop == clip.bounds.minY)
	}

	/** The view is hidden while a channel is not selected, and lines keep
	 arriving. Opening the channel has to show those lines: a reader who was at
	 the end when they left the channel comes back to the end. */
	@Test("A transcript that was following the end scrolls to it when shown again")
	func hiddenTranscriptFollowingTheEndScrollsToItWhenShown() throws {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 200),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let controller = TranscriptController(item: session, in: window)
		let transcriptView = controller.ensureBackingView()
		transcriptView.frame = NSRect(x: 0, y: 0, width: 800, height: 200)

		/* Detached, as a channel that is not selected is: nothing on screen. */
		transcriptView.appendLines((1 ... 200).map(message))

		window.contentView = transcriptView
		transcriptView.layoutSubtreeIfNeeded()

		let textView = try textView(of: transcriptView)
		let scrollView = try #require(textView.enclosingScrollView)
		let clip = scrollView.contentView
		/* The document settles its height a turn or two after landing in the
		 window, and the view follows it through notifications delivered on a
		 later main-actor turn, so the run loop is spun until it has. */
		var visibleBottom = clip.bounds.maxY - scrollView.contentInsets.bottom
		for _ in 0 ..< 200 where abs(visibleBottom - textView.frame.maxY) >= 2 {
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
			visibleBottom = clip.bounds.maxY - scrollView.contentInsets.bottom
		}

		/* Taller than the viewport, or the scroll would prove nothing. */
		#expect(textView.frame.maxY > clip.bounds.height)
		#expect(abs(visibleBottom - textView.frame.maxY) < 2)
	}

	/** The deferred scroll is performed by the view's layout pass, so the pass
	 has to be asked for. A hidden view that is never marked dirty never lays
	 out again, and the transcript stays parked where the reader left it. */
	@Test("A scroll to the end asked for while hidden marks the view for layout")
	func hiddenScrollToBottomRequestsLayout() {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((1 ... 20).map(message))
		transcriptView.layoutSubtreeIfNeeded()
		transcriptView.isHidden = true
		transcriptView.layoutSubtreeIfNeeded()
		#expect(transcriptView.needsLayout == false)

		transcriptView.scrollToBottom()

		#expect(transcriptView.needsLayout)
	}

	/// The two ways a reader moves off the end of the transcript.
	enum TranscriptNavigation: String, CustomTestStringConvertible {
		case usingJump
		case usingFind

		var testDescription: String {
			rawValue
		}
	}

	/** Both ways of navigating have to stop the transcript following the end,
	 or the next line to arrive takes the reader off what they navigated to.

	 Find used to leave the flag alone: `performFindAction(_:)` handed the
	 command to the text view's find bar and never said that the reader was no
	 longer at the end, so the first message to arrive scrolled the match out of
	 sight. */
	@Test(
		"Navigating away suspends bottom following until it is explicitly resumed",
		arguments: [TranscriptNavigation.usingJump, .usingFind]
	)
	func navigationSuspendsBottomFollowing(_ navigation: TranscriptNavigation) throws {
		let copyOnSelect = SettingsKeys.Messages.copyOnSelect.value
		defer { SettingsKeys.Messages.copyOnSelect.value = copyOnSelect }
		SettingsKeys.Messages.copyOnSelect.value = false
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 200).map(message))
		let textView = try textView(of: transcriptView)
		let scrollView = try #require(textView.enclosingScrollView)
		switch navigation {
		case .usingJump:
			#expect(transcriptView.jump(to: "message 0"))
		case .usingFind:
			/* The find bar is `NSTextFinder`'s and it has no search session in a
			 test process, so the transcript's own half of the command is what is
			 driven here: the command suspends following, and the scroll onto the
			 first line stands for the one the bar performs onto a match.
			 The bar is turned off because a step that finds nothing plays the
			 system alert. */
			textView.usesFindBar = false
			transcriptView.performFindAction(.nextMatch)
			textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
		}
		// A pending first layout must not undo the navigation either.
		transcriptView.layoutSubtreeIfNeeded()
		transcriptView.appendLines((200 ..< 220).map(message))
		let layoutManager = try #require(textView.textLayoutManager)
		layoutManager.ensureLayout(for: layoutManager.documentRange)
		textView.sizeToFit()
		#expect(scrollView.contentView.bounds.maxY < textView.frame.maxY - 100)

		transcriptView.scrollToBottom()
		transcriptView.appendLines([message(220)])
		let visibleBottom = scrollView.contentView.bounds.maxY - scrollView.contentInsets.bottom
		#expect(abs(visibleBottom - textView.frame.maxY) < 2)
	}

	@Test("Opening the find bar at the end keeps following it, and stepping to a match stops")
	func openingFindKeepsFollowing() {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 20).map(message))
		transcriptView.scrollToBottom()
		#expect(transcriptView.followsBottom)

		transcriptView.performFindAction(.showFindInterface)
		#expect(transcriptView.followsBottom)

		transcriptView.performFindAction(.nextMatch)
		#expect(transcriptView.followsBottom == false)
	}

	/** ⌘G and ⇧⌘G are pressed while the reader is typing in the find field or
	 in the message field, so stepping through matches must leave the keyboard
	 where it is. Every find command used to take it for the transcript. */
	@Test("Stepping through matches leaves the keyboard where it is")
	func steppingThroughMatchesKeepsFirstResponder() throws {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 20).map(message))
		let window = try #require(transcriptView.window)
		let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
		transcriptView.addSubview(field)
		#expect(window.makeFirstResponder(field))
		let editor = window.firstResponder

		/* Without the find bar only the transcript's own half of the command
		 runs. A step that finds nothing would play the system alert. */
		let textView = try textView(of: transcriptView)
		textView.usesFindBar = false
		transcriptView.performFindAction(.nextMatch)
		#expect(window.firstResponder === editor)
		transcriptView.performFindAction(.previousMatch)
		#expect(window.firstResponder === editor)
		textView.usesFindBar = true

		/* Opening the bar is the one command that does take the keyboard: it is
		 how the reader gets to the search field at all. */
		transcriptView.performFindAction(.showFindInterface)
		#expect(window.firstResponder !== editor)
	}

	@Test("An unknown jump target leaves bottom following enabled")
	func failedJumpKeepsBottomFollowing() throws {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 200).map(message))
		transcriptView.layoutSubtreeIfNeeded()
		#expect(transcriptView.jump(to: "missing") == false)
		transcriptView.appendLines([message(200)])
		let textView = try textView(of: transcriptView)
		let scrollView = try #require(textView.enclosingScrollView)
		let visibleBottom = scrollView.contentView.bounds.maxY - scrollView.contentInsets.bottom
		#expect(abs(visibleBottom - textView.frame.maxY) < 2)
	}

	/// TextKit estimates the height of text it has not laid out and settles it
	/// later, usually by a line or less. A reader at the end is following the
	/// end, not a band near it.
	@Test("A transcript following the end stays on it when the document settles by less than the follow slack")
	func smallDocumentGrowthIsFollowed() throws {
		let transcriptView = makeTranscriptView()
		transcriptView.appendLines((0 ..< 200).map(message))
		transcriptView.layoutSubtreeIfNeeded()
		transcriptView.scrollToBottom()
		let textView = try textView(of: transcriptView)
		let scrollView = try #require(textView.enclosingScrollView)
		let clip = scrollView.contentView
		try #require(abs(clip.bounds.maxY - scrollView.contentInsets.bottom - textView.frame.maxY) < 2)

		let growth = TranscriptMetrics.followBottomSlack / 2
		textView.setFrameSize(NSSize(width: textView.frame.width, height: textView.frame.height + growth))

		#expect(abs(clip.bounds.maxY - scrollView.contentInsets.bottom - textView.frame.maxY) < 2)
	}
}
