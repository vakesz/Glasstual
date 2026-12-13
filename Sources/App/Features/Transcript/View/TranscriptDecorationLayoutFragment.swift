// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/** How a run marked `transcriptPill` is drawn: a capsule in `fill`, outlined
 in `stroke` when there is one.

 `Hashable`, because the value is boxed into an `NSAttributedString`
 attribute; see ``TranscriptReactionTarget``. */
nonisolated struct TranscriptPillStyle: Hashable {
	let fill: NSColor
	let stroke: NSColor?
}

/** The layout fragment for a paragraph that carries a decoration: the
 hairlines beside a marker's caption, the tint of a row that mentions the
 reader, or the capsules behind reaction chips. It draws the paragraph as
 TextKit 2 would, with the decorations around the text.

 This is where TextKit 2 puts a paragraph's decoration. The alternatives --
 an `NSTextBlock` border in the paragraph style, or an attachment cell for a
 chip -- are TextKit 1 features, and a text view whose storage holds one is
 silently moved back to TextKit 1. A chip stays text, so selecting, copying,
 clicking and VoiceOver treat it as they treat any other run. */
final nonisolated class TranscriptDecorationLayoutFragment: NSTextLayoutFragment { // nonisolated: immutable
	/// The hairlines' colour, drawn either side of the centred caption.
	let ruleColor: NSColor?
	/// The ground the whole paragraph stands on.
	let rowTint: NSColor?

	/// The space between a hairline and the caption it flanks.
	static let ruleGap: CGFloat = 8
	/// How far the row tint stays inside the container's edges.
	static let tintInset: CGFloat = 4
	static let tintCornerRadius: CGFloat = 6
	/// How far the row tint and a capsule reach past the text they stand behind.
	static let tintOutset: CGFloat = 2
	static let pillVerticalPadding: CGFloat = 1.5

	init(textElement: NSTextElement, range: NSTextRange?, ruleColor: NSColor?, rowTint: NSColor?) {
		self.ruleColor = ruleColor
		self.rowTint = rowTint
		super.init(textElement: textElement, range: range)
	}

	@available(*, unavailable)
	required init?(coder _: NSCoder) {
		fatalError("TranscriptDecorationLayoutFragment is not archived")
	}

	/** The container's usable width, relative to the fragment's origin. The
	 fragment's own frame is only what its text used -- the centred caption of
	 a marker, say -- so the decorations are measured from the container's
	 edges instead. */
	private var containerBounds: CGRect {
		let container = textLayoutManager?.textContainer
		let padding = container?.lineFragmentPadding ?? 0
		let width = (container?.size.width ?? layoutFragmentFrame.width) - padding * 2
		return CGRect(x: padding - layoutFragmentFrame.minX, y: 0, width: max(0, width), height: 0)
	}

	/// The lines' typographic extent, top to bottom.
	private var linesBounds: CGRect {
		textLineFragments.reduce(CGRect.null) { $0.union($1.typographicBounds) }
	}

	/// The surface has to cover the decorations, which lie outside the text's
	/// own bounds on both sides.
	override var renderingSurfaceBounds: CGRect {
		let lines = linesBounds.isNull ? .zero : linesBounds
		let container = containerBounds
		let decorations = CGRect(
			x: container.minX,
			y: lines.minY - Self.tintOutset,
			width: container.width,
			height: lines.height + Self.tintOutset * 2
		)
		return super.renderingSurfaceBounds.union(decorations)
	}

	override func draw(at point: CGPoint, in context: CGContext) {
		context.saveGState()
		if let rowTint {
			drawRowTint(rowTint, at: point, in: context)
		}
		drawPills(at: point, in: context)
		context.restoreGState()

		super.draw(at: point, in: context)

		if let ruleColor {
			context.saveGState()
			context.setFillColor(ruleColor.cgColor)
			for rule in ruleRects() {
				context.fill(rule.offsetBy(dx: point.x, dy: point.y))
			}
			context.restoreGState()
		}
	}

	private func drawRowTint(_ tint: NSColor, at point: CGPoint, in context: CGContext) {
		guard linesBounds.isNull == false else { return }
		let container = containerBounds
		let rect = CGRect(
			x: container.minX + Self.tintInset,
			y: linesBounds.minY - Self.tintOutset,
			width: max(0, container.width - Self.tintInset * 2),
			height: linesBounds.height + Self.tintOutset * 2
		).offsetBy(dx: point.x, dy: point.y)
		context.setFillColor(tint.cgColor)
		context.addPath(CGPath(
			roundedRect: rect,
			cornerWidth: Self.tintCornerRadius,
			cornerHeight: Self.tintCornerRadius,
			transform: nil
		))
		context.fillPath()
	}

	private func drawPills(at point: CGPoint, in context: CGContext) {
		for (rect, style) in pillRects() {
			let capsule = rect.offsetBy(dx: point.x, dy: point.y)
			let radius = capsule.height / 2
			let path = CGPath(roundedRect: capsule, cornerWidth: radius, cornerHeight: radius, transform: nil)
			context.setFillColor(style.fill.cgColor)
			context.addPath(path)
			context.fillPath()
			if let stroke = style.stroke {
				let inner = capsule.insetBy(dx: 0.5, dy: 0.5)
				context.setStrokeColor(stroke.cgColor)
				context.setLineWidth(1)
				context.addPath(CGPath(
					roundedRect: inner,
					cornerWidth: inner.height / 2,
					cornerHeight: inner.height / 2,
					transform: nil
				))
				context.strokePath()
			}
		}
	}

	/** Each marked run's capsule, relative to the fragment's origin: from the
	 run's leading to its trailing edge on each line it lies on, as tall as
	 its font around the baseline. */
	func pillRects() -> [(CGRect, TranscriptPillStyle)] {
		var rects: [(CGRect, TranscriptPillStyle)] = []
		for line in textLineFragments {
			let string = line.attributedString
			let lineRange = NSIntersectionRange(line.characterRange, NSRange(location: 0, length: string.length))
			guard lineRange.length > 0 else { continue }
			string.enumerateAttribute(.transcriptPill, in: lineRange) { value, range, _ in
				guard let style = value as? TranscriptPillStyle else { return }
				let start = line.locationForCharacter(at: range.location).x
				let end = line.locationForCharacter(at: NSMaxRange(range)).x
				let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
					?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
				let bounds = line.typographicBounds
				let baseline = bounds.minY + line.glyphOrigin.y
				let rect = CGRect(
					x: bounds.minX + min(start, end),
					y: baseline - font.ascender - Self.pillVerticalPadding,
					width: abs(end - start),
					height: font.ascender - font.descender + Self.pillVerticalPadding * 2
				)
				guard rect.width > 0 else { return }
				rects.append((rect, style))
			}
		}
		return rects
	}

	/** The hairlines either side of the first line's caption, relative to the
	 fragment's origin, centred on the caption. A paragraph with no caption
	 to speak of gets one hairline across the container. */
	func ruleRects() -> [CGRect] {
		guard let line = textLineFragments.first else { return [] }
		let container = containerBounds
		let bounds = line.typographicBounds
		let y = (bounds.midY - 0.5).rounded()
		let string = line.attributedString
		/* The caption ends where its newline starts. */
		var captionEnd = NSMaxRange(line.characterRange)
		while captionEnd > line.characterRange.location,
		      (string.string as NSString).character(at: captionEnd - 1) == 0x0A
		{
			captionEnd -= 1
		}
		guard captionEnd > line.characterRange.location else {
			return [CGRect(x: container.minX, y: y, width: container.width, height: 1)]
		}
		let start = bounds.minX + line.locationForCharacter(at: line.characterRange.location).x
		let end = bounds.minX + line.locationForCharacter(at: captionEnd).x
		let captionMin = min(start, end) - Self.ruleGap
		let captionMax = max(start, end) + Self.ruleGap
		return [
			CGRect(x: container.minX, y: y, width: max(0, captionMin - container.minX), height: 1),
			CGRect(x: captionMax, y: y, width: max(0, container.maxX - captionMax), height: 1),
		].filter { $0.width > 0 }
	}
}
