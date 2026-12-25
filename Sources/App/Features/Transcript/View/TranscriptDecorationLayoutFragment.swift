// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/** How the shape behind a run is drawn: a reaction's capsule or a message's
 bubble in `fill`, outlined in `stroke` when there is one.

 `Hashable`, because the value is boxed into an `NSAttributedString`
 attribute; see ``TranscriptReactionTarget``. */
nonisolated struct TranscriptShapeStyle: Hashable {
	let fill: NSColor
	let stroke: NSColor?
}

/** The layout fragment for a paragraph that carries a decoration: the
 hairlines beside a marker's caption, the tint of a row that mentions the
 reader, a message's bubble, or the capsules behind reaction chips. It draws the paragraph as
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
	/// The rounded shape behind the message body.
	let bubble: TranscriptShapeStyle?

	/// The space between a hairline and the caption it flanks.
	static let ruleGap: CGFloat = 8
	/// How far the row tint stays inside the container's edges.
	static let tintInset: CGFloat = 4
	static let tintCornerRadius: CGFloat = 6
	/// How far the row tint and a capsule reach past the text they stand behind.
	static let tintOutset: CGFloat = 2
	static let pillVerticalPadding: CGFloat = 1.5

	init(textElement: NSTextElement, range: NSTextRange?, ruleColor: NSColor?, rowTint: NSColor?, bubble: TranscriptShapeStyle? = nil) {
		self.ruleColor = ruleColor
		self.rowTint = rowTint
		self.bubble = bubble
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

	/// The furthest a decoration reaches above and below the lines.
	private static let verticalOutset = max(tintOutset, TranscriptMetrics.bubblePadding.height)

	/// The surface has to cover the decorations, which lie outside the text's
	/// own bounds on both sides.
	override var renderingSurfaceBounds: CGRect {
		let lines = linesBounds.isNull ? .zero : linesBounds
		let container = containerBounds
		let decorations = CGRect(
			x: container.minX,
			y: lines.minY - Self.verticalOutset,
			width: container.width,
			height: lines.height + Self.verticalOutset * 2
		)
		return super.renderingSurfaceBounds.union(decorations)
	}

	override func draw(at point: CGPoint, in context: CGContext) {
		context.saveGState()
		if let rowTint {
			drawRowTint(rowTint, at: point, in: context)
		}
		if let bubble, let rect = bubbleRect() {
			draw(
				bubble,
				in: rect.offsetBy(dx: point.x, dy: point.y),
				cornerRadius: min(TranscriptMetrics.bubbleCornerRadius, rect.height / 2),
				context: context
			)
			drawBubbleMark(in: rect, at: point, context: context)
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

	/** The bubble, relative to the fragment's origin: around the widest line of
	 the message, its delivery mark and its reactions. A paragraph is in a
	 bubble whole, so each line counts as wide as it is set, whichever way its
	 characters run. */
	func bubbleRect() -> CGRect? {
		var bounds = CGRect.null
		for line in textLineFragments {
			let string = line.attributedString
			/* The document's last paragraph ends in an empty line of its own. */
			let range = NSIntersectionRange(line.characterRange, NSRange(location: 0, length: string.length))
			guard range.length > 0, string.attribute(.transcriptBubble, at: range.location, effectiveRange: nil) != nil else { continue }
			bounds = bounds.union(line.typographicBounds)
		}
		guard bounds.isNull == false, bounds.width > 0 else { return nil }
		return bounds.insetBy(dx: -TranscriptMetrics.bubblePadding.width, dy: -TranscriptMetrics.bubblePadding.height)
	}

	private func drawBubbleMark(in bubble: CGRect, at point: CGPoint, context: CGContext) {
		guard let (image, rect) = bubbleMark(in: bubble) else { return }
		let previous = NSGraphicsContext.current
		NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
		image.draw(
			in: rect.offsetBy(dx: point.x, dy: point.y),
			from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
		)
		NSGraphicsContext.current = previous
	}

	/** The delivery mark and where it goes, relative to the fragment's origin:
	 the corner of the bubble the last line ends toward, which is the bottom
	 right one unless the message reads from right to left. */
	func bubbleMark(in bubble: CGRect) -> (image: NSImage, rect: CGRect)? {
		/* The document's last paragraph ends in an empty line, so the line is
		 found by what it carries. */
		for line in textLineFragments.reversed() {
			let string = line.attributedString
			let range = NSIntersectionRange(line.characterRange, NSRange(location: 0, length: string.length))
			var mark: (NSImage, CGRect)?
			string.enumerateAttribute(.transcriptBubbleMark, in: range) { value, run, stop in
				guard let image = value as? NSImage else { return }
				let endsLeftward = line.locationForCharacter(at: NSMaxRange(run)).x < line.locationForCharacter(at: run.location).x
				let inset = TranscriptMetrics.bubblePadding.width
				mark = (image, CGRect(
					x: endsLeftward ? bubble.minX + inset : bubble.maxX - inset - image.size.width,
					y: line.typographicBounds.midY - image.size.height / 2,
					width: image.size.width,
					height: image.size.height
				))
				stop.pointee = true
			}
			if let mark {
				return mark
			}
		}
		return nil
	}

	private func drawPills(at point: CGPoint, in context: CGContext) {
		for (rect, style) in pillRects() {
			draw(style, in: rect.offsetBy(dx: point.x, dy: point.y), cornerRadius: rect.height / 2, context: context)
		}
	}

	private func draw(_ style: TranscriptShapeStyle, in rect: CGRect, cornerRadius: CGFloat, context: CGContext) {
		context.setFillColor(style.fill.cgColor)
		context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
		context.fillPath()
		guard let stroke = style.stroke else { return }
		/* The line is centred on its path, so the path stands half a point in. */
		let inner = rect.insetBy(dx: 0.5, dy: 0.5)
		let innerRadius = max(0, cornerRadius - 0.5)
		context.setStrokeColor(stroke.cgColor)
		context.setLineWidth(1)
		context.addPath(CGPath(roundedRect: inner, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
		context.strokePath()
	}

	/** Each marked run's capsule, relative to the fragment's origin: from the
	 run's leading to its trailing edge on each line it lies on, as tall as
	 its font around the baseline. */
	func pillRects() -> [(CGRect, TranscriptShapeStyle)] {
		pills().map { ($0.rect, $0.style) }
	}

	/// The reaction whose chip is drawn under `point`. The whole capsule counts,
	/// with the padding and the marks inside it that name no reaction.
	func reaction(at point: CGPoint) -> TranscriptReactionTarget? {
		pills().first { $0.rect.contains(point) }?.reaction
	}

	private struct Pill {
		let rect: CGRect
		let style: TranscriptShapeStyle
		let reaction: TranscriptReactionTarget?
	}

	private func pills() -> [Pill] {
		var pills: [Pill] = []
		for line in textLineFragments {
			let string = line.attributedString
			let lineRange = NSIntersectionRange(line.characterRange, NSRange(location: 0, length: string.length))
			guard lineRange.length > 0 else { continue }
			string.enumerateAttribute(.transcriptPill, in: lineRange) { value, range, _ in
				guard let style = value as? TranscriptShapeStyle else { return }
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
				var reaction: TranscriptReactionTarget?
				string.enumerateAttribute(.transcriptReaction, in: range) { value, _, stop in
					reaction = value as? TranscriptReactionTarget
					stop.pointee = ObjCBool(reaction != nil)
				}
				pills.append(Pill(rect: rect, style: style, reaction: reaction))
			}
		}
		return pills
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
