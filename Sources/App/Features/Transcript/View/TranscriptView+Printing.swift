// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/// The text view a transcript is printed from. The print operation holds the
/// view, and the view the delegate its layout manager holds weakly.
final class TranscriptPrintView: NSTextView {
	let decorationLayoutDelegate = TranscriptDecorationLayoutDelegate()
}

extension TranscriptView {
	/** Prints the transcript as it stands, on paper.

	 `NSPrintOperation` paginates whatever view it is handed, and the one on
	 screen is the wrong one: its colours are already resolved for the reader's
	 appearance, so a dark theme prints a black page with pale text hidden in
	 it. A throw-away text view is laid out instead, against the theme's light
	 half, with the conversation, its network and the date at the head of every
	 page and the page number at the foot. */
	func printContent() {
		guard let window else { return }
		/* A copy of the shared settings: the running head belongs to this
		 operation, not to every print the application starts afterwards. */
		let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
		/* What makes AppKit draw the running head and foot: the head is the job
		 title beside the date, and the foot is the page number. */
		printInfo.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = true

		let operation = NSPrintOperation(view: makePrintView(for: printInfo), printInfo: printInfo)
		if printedDocumentTitle.isEmpty == false {
			operation.jobTitle = printedDocumentTitle
		}
		operation.showsPrintPanel = true
		operation.showsProgressPanel = true
		operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
	}

	/** The whole transcript laid out for the width between a page's margins,
	 which is where the operation draws; anything wider is cut off.

	 Laid out to its end before it is measured: TextKit 2 estimates the height
	 of what it has not reached, and the operation counts its pages from the
	 view's height. */
	func makePrintView(for printInfo: NSPrintInfo) -> TranscriptPrintView {
		let pageSize = NSSize(
			width: printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin,
			height: printInfo.paperSize.height - printInfo.topMargin - printInfo.bottomMargin
		)
		let printView = TranscriptPrintView(usingTextLayoutManager: true)
		printView.frame = NSRect(origin: .zero, size: pageSize)
		printView.isEditable = false
		printView.isHorizontallyResizable = false
		printView.isVerticallyResizable = true
		printView.textContainer?.widthTracksTextView = true
		printView.textLayoutManager?.delegate = printView.decorationLayoutDelegate
		printView.textStorage?.setAttributedString(printableDocument())
		if let layoutManager = printView.textLayoutManager {
			layoutManager.ensureLayout(for: layoutManager.documentRange)
			let height = layoutManager.usageBoundsForTextContainer.maxY + printView.textContainerInset.height * 2
			printView.setFrameSize(NSSize(width: pageSize.width, height: max(pageSize.height, ceil(height))))
		}
		return printView
	}

	/// The transcript rendered a second time against the light palette. The
	/// document on screen cannot be reused: its colours are already resolved.
	private func printableDocument() -> NSAttributedString {
		renderingForPrint {
			/* Before and after: the nickname colours this pass resolves are the
			 light ones, and the transcript on screen must not be handed them. */
			beginNicknameColorBatch()
			let paper = NSMutableAttributedString()
			for line in document.lines {
				paper.append(renderVisibleLine(line))
			}
			beginNicknameColorBatch()
			return paper
		}
	}

	/// What the printer queue and the running head call this job: the
	/// conversation and the network it is on.
	private var printedDocumentTitle: String {
		let controller = viewController
		return [controller?.associatedConversation?.name, controller?.associatedSession?.networkNameAlt]
			.compactMap(\.self)
			.filter { $0.isEmpty == false }
			.joined(separator: " — ")
	}
}
