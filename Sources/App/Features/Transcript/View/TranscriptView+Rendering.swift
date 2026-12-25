// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

/** How one semantic row becomes the characters the transcript draws.

 Everything here reads the theme and produces attributed text; nothing here
 touches the document, the selection or the scroll position, which is what lets
 a theme change re-render the rows the adapter already holds. */
extension TranscriptView {
	/** One theme role, resolved for whatever this render is for.

	 Every colour below goes through here so that laying the transcript out for
	 paper has one thing to change: the printed copy is drawn against the
	 theme's light half, because paper is white. */
	func themeColor(_ role: AdaptiveTranscriptColor) -> NSColor {
		rendersForPrint
			? role.resolved(isDark: false)
			: themeStore.resolved(role)
	}

	func render(_ line: TranscriptRow) -> NSAttributedString {
		let controller = themeStore
		let header = line.header(using: controller.theme)
		let result = NSMutableAttributedString()
		for marker in line.markers {
			let start = result.length
			result.append(render(marker, lineNumber: line.lineNumber))
			result.addAttribute(.transcriptSelectionSegment, value: marker.selectionSegment,
			                    range: NSRange(location: start, length: result.length - start))
		}
		let theme = controller.theme
		let rowStart = result.length
		let bubble = bubbleStyle(for: line)
		let (headerParagraph, paragraph) = rowParagraphs(isBubble: bubble != nil)

		if bubble == nil {
			appendTimestamp(header.timestamp, for: line, paragraph: headerParagraph, to: result)
			if header.nickname.isEmpty == false {
				appendNickname(header.nickname, followedBy: "  ", for: line, paragraph: headerParagraph, to: result)
			}
		} else if line.continuesGroup == false || line.markers.isEmpty == false {
			/* The name leads, and the punctuation that sets it off from words on
			 the same line has none to set it off from. */
			let nickname = header.nickname.hasSuffix(":") ? String(header.nickname.dropLast()) : header.nickname
			appendNickname(nickname, followedBy: "  ", for: line, paragraph: headerParagraph, to: result)
			appendTimestamp(header.timestamp, endingWith: "\n", for: line, paragraph: headerParagraph, to: result)
		}

		let bodyMetadata = metadataAttributes(for: line, paragraph: paragraph)
		let bodyStart = result.length
		let body = renderBody(of: line, paragraph: paragraph)
		TranscriptIsolate.appendIsolated(body, to: result, isolateAttributes: bodyMetadata)
		result.addAttribute(.transcriptSelectionSegment, value: "body",
		                    range: NSRange(location: bodyStart, length: result.length - bodyStart))
		let detailsStart = result.length
		appendDeliveryAndReactions(for: line, to: result, paragraph: paragraph)
		if let bubble {
			result.addAttribute(
				.transcriptBubble, value: bubble, range: NSRange(location: bodyStart, length: result.length - bodyStart)
			)
		}
		for media in document.inlineMedia[line.lineNumber] ?? [] {
			switch media {
			case let .image(image): append(image, to: result, paragraph: paragraph)
			case let .placeholder(placeholder): append(placeholder, to: result, paragraph: paragraph)
			}
		}
		result.append(NSAttributedString(string: "\n", attributes: bodyMetadata))
		result.addAttribute(.transcriptSelectionSegment, value: "details",
		                    range: NSRange(location: detailsStart, length: result.length - detailsStart))
		/* A mention grounds the whole row in the theme's highlight, every
		 paragraph of it, rather than the matched words alone. A bubble takes
		 the highlight itself. */
		if line.body.isHighlight, bubble == nil {
			result.addAttribute(
				.transcriptRowTint,
				value: themeColor(theme.palette.highlightBackground),
				range: NSRange(location: rowStart, length: result.length - rowStart)
			)
		}
		return result
	}

	private func appendTimestamp(
		_ timestamp: String,
		endingWith ending: String = "  ",
		for line: TranscriptRow,
		paragraph: NSParagraphStyle,
		to result: NSMutableAttributedString
	) {
		var attributes = metadataAttributes(for: line, paragraph: paragraph)
		attributes[.transcriptSelectionSegment] = "timestamp"
		result.append(NSAttributedString(string: timestamp + ending, attributes: attributes))
	}

	private func appendNickname(
		_ nickname: String,
		followedBy separator: String,
		for line: TranscriptRow,
		paragraph: NSParagraphStyle,
		to result: NSMutableAttributedString
	) {
		let profile = line.nickname.flatMap { $0.isEmpty ? nil : senderProfile($0) }
		let attributes = nicknameAttributes(for: line, paragraph: paragraph, profileColor: profile?.color).merging([
			.transcriptSelectionSegment: "nickname",
		]) { _, new in new }
		/* The gap after the name, and the isolate the name is drawn in, carry
		 none of the name's click action: they are not the name, and the
		 popover is anchored to the name alone. */
		var separatorAttributes = attributes
		separatorAttributes.removeValue(forKey: .transcriptAction)
		if let profile, profile.displayName != nil || profile.avatar != nil {
			appendSender(
				profile, nickname: nickname, spokenNickname: line.nickname ?? nickname, nameAttributes: attributes,
				separatorAttributes: separatorAttributes, metadata: metadataAttributes(for: line, paragraph: paragraph),
				to: result
			)
		} else {
			TranscriptIsolate.appendIsolated(
				NSAttributedString(string: nickname, attributes: attributes),
				to: result,
				isolateAttributes: separatorAttributes
			)
		}
		result.append(NSAttributedString(string: separator, attributes: separatorAttributes))
	}

	/// The paragraph the time and name are in, and the one the message is in:
	/// the same one, unless the message stands in a bubble under them.
	private func rowParagraphs(isBubble: Bool) -> (header: NSParagraphStyle, body: NSParagraphStyle) {
		let theme = themeStore.theme
		guard isBubble else {
			let shared = TranscriptMetrics.transcriptParagraph(
				lineSpacing: theme.lineSpacing,
				messageSpacing: theme.messageSpacing,
				horizontalPadding: theme.horizontalPadding
			)
			return (shared, shared)
		}
		return (
			TranscriptMetrics.bubbleHeaderParagraph(
				lineSpacing: theme.lineSpacing,
				messageSpacing: theme.messageSpacing,
				horizontalPadding: theme.horizontalPadding
			),
			TranscriptMetrics.bubbleParagraph(
				lineSpacing: theme.lineSpacing,
				horizontalPadding: theme.horizontalPadding
			)
		)
	}

	/// What the row says, with the words a screen reader hears in place of a
	/// highlight's colour or a deleted message's italics.
	private func renderBody(of line: TranscriptRow, paragraph: NSParagraphStyle) -> NSAttributedString {
		let body = NSMutableAttributedString()
		/* A bubble is one paragraph, so the lines of a message are broken
		 inside it. */
		let lineBreak = bubbleStyle(for: line) == nil ? "\n" : TranscriptMetrics.lineSeparator
		for run in line.body.runs {
			body.append(NSAttributedString(
				string: run.text.replacing("\n", with: lineBreak),
				attributes: runAttributes(run, line: line, paragraph: paragraph)
			))
		}
		if line.body.isHighlight, body.length > 0 {
			/* A highlight is drawn in colour, so the word is what a screen reader
			 hears first; whatever the first run already says follows it. */
			let existing = body.attribute(.accessibilityCustomText, at: 0, effectiveRange: nil) as? [String] ?? []
			body.addAttribute(
				.accessibilityCustomText,
				value: TranscriptHighlightCue.spokenText(
					prefix: String(localized: .Transcript.highlightAccessibility),
					existing: existing
				),
				range: (body.string as NSString).rangeOfComposedCharacterSequence(at: 0)
			)
		}
		if line.lineType == .redacted, body.length > 0 {
			/* The placeholder is italic text, which says nothing to a screen
			 reader about why the message is gone; the word is spoken first. */
			body.addAttribute(
				.accessibilityCustomText,
				value: [String(localized: .Transcript.messageDeletedAccessibility)],
				range: (body.string as NSString).rangeOfComposedCharacterSequence(at: 0)
			)
		}
		return body
	}

	/// How the parts of a row that are not anybody's words are drawn: the
	/// timestamp, the isolates and the line's end.
	func metadataAttributes(
		for line: TranscriptRow,
		paragraph: NSParagraphStyle
	) -> [NSAttributedString.Key: Any] {
		let controller = themeStore
		let palette = controller.theme.palette
		/* Digits of one width keep the column straight, and the theme's
		 timestamp role keeps the clock from competing with the name beside it. */
		return lineAttributes(for: line).merging([
			.font: NSFont.monospacedDigitSystemFont(
				ofSize: max(9, effectiveFont(controller).pointSize - 1),
				weight: .regular
			),
			.foregroundColor: themeColor(palette.timestampText),
			.paragraphStyle: paragraph,
		]) { _, new in new }
	}

	func nicknameAttributes(
		for line: TranscriptRow,
		paragraph: NSParagraphStyle,
		profileColor: ProfileColor? = nil
	) -> [NSAttributedString.Key: Any] {
		let controller = themeStore
		let palette = controller.theme.palette
		let fallback = line.memberType == .localUser ? palette.localNickname : palette.remoteNickname
		let color = SettingsKeys.Messages.disableNicknameColorHashing.value
			? themeColor(fallback)
			: nicknameColor(for: line.nickname ?? "", profileColor: profileColor)
		return lineAttributes(for: line).merging([
			.font: NSFontManager.shared.convert(effectiveFont(controller), toHaveTrait: .boldFontMask),
			.foregroundColor: color,
			.paragraphStyle: paragraph,
			.transcriptNickname: line.nickname ?? "",
			.transcriptAction: TranscriptAction.nickname(line.nickname ?? ""),
		]) { _, new in new }
	}

	func runAttributes(
		_ run: TranscriptTextRun,
		line: TranscriptRow,
		paragraph: NSParagraphStyle
	) -> [NSAttributedString.Key: Any] {
		let controller = themeStore
		let palette = controller.theme.palette
		var attributes = lineAttributes(for: line)
		var font = effectiveFont(controller)
		if run.traits
			.contains(.monospace)
		{
			font = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
		}
		if run.traits.contains(.bold) {
			font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
		}
		if run.traits.contains(.italic) {
			font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
		}
		attributes[.font] = font
		attributes[.paragraphStyle] = paragraph
		let colors = TranscriptReverseColors.resolve(
			foreground: resolved(run.foreground) ?? themeColor(
				line.lineType == .privateMessage || line.lineType == .action ? palette.primaryText : palette.eventText
			),
			background: resolved(run.background),
			isReversed: run.traits.contains(.reverse),
			fallbackBackground: bubbleStyle(for: line)?.fill ?? themeColor(palette.background)
		)
		attributes[.foregroundColor] = colors.foreground
		if let background = colors.background {
			attributes[.backgroundColor] = background
		}
		if run.traits.contains(.highlighted) {
			/* The row carries the highlight's ground; the matched words are set
			 apart by weight, in the text role measured against that ground. */
			attributes[.font] = Self.emphasized(font)
			attributes[.foregroundColor] = themeColor(palette.highlightText)
			/* The colours are the whole of the cue otherwise, so a reader who has
			 asked to be told things without colour gets a line under the run. */
			if TranscriptHighlightCue.underlinesRun(
				isHighlighted: true,
				differentiatesWithoutColor: NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
			) {
				attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
				attributes[.underlineColor] = themeColor(palette.highlightText)
			}
		}
		if run.traits.contains(.strikethrough) {
			attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
		}
		if run.traits.contains(.underline) {
			attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
		}
		let actionColor: NSColor?
		switch run.action {
		case let .link(url):
			attributes[.link] = url
			actionColor = themeColor(palette.link)
		case let .channel(name):
			attributes[.transcriptAction] = TranscriptAction.channel(name)
			actionColor = themeColor(palette.link)
		case let .nickname(name):
			attributes[.transcriptAction] = TranscriptAction.nickname(name)
			attributes[.transcriptNickname] = name
			actionColor = nicknameColor(for: name)
		case nil:
			actionColor = nil
		}
		if let actionColor, TranscriptHighlightCue.actionColorsRun(isHighlighted: run.traits.contains(.highlighted)) {
			attributes[.foregroundColor] = actionColor
		}
		return attributes
	}

	/// A nickname's colour, remembered for the batch being rendered. Resolving
	/// one reads the pinned-colour dictionary out of the defaults store, and a
	/// batch of lines asks for the same few names repeatedly -- so the table is
	/// read on the first name the cache misses and reused for every one after.
	func nicknameColor(for nickname: String, profileColor: ProfileColor? = nil) -> NSColor {
		/* The colour the person chose is part of the key, so choosing another
		 is not answered from the cache. */
		let key = profileColor.map { "\(nickname)\u{0}\($0.hexString)" } ?? nickname
		if let cached = nicknameColors[key] {
			return cached
		}
		let overrides = nicknameColorOverrides ?? NicknameColors.overridesSnapshot()
		nicknameColorOverrides = overrides
		/* A printed copy asks for the light appearance's names for the reason
		 every other colour does: the pale ones a dark theme uses disappear. */
		let color = NicknameColors.color(
			for: nickname,
			profileColor: profileColor,
			isDark: rendersForPrint ? false : LiveThemeSnapshot.current.isDarkAppearance,
			overrides: overrides
		)
		nicknameColors[key] = color
		return color
	}

	/// At least semibold: a bold run stays bold, anything lighter is raised.
	static func emphasized(_ font: NSFont) -> NSFont {
		let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
		let weight = (traits?[.weight] as? NSNumber).map { NSFont.Weight(CGFloat($0.doubleValue)) } ?? .regular
		guard weight < .semibold else { return font }
		let descriptor = font.fontDescriptor.addingAttributes([
			.traits: [NSFontDescriptor.TraitKey.weight: NSFont.Weight.semibold],
		])
		return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
	}

	/// The bubble a row's words stand in. Only what somebody said gets one: a
	/// join, a mode change or an action, which starts with the name of who does
	/// it, stays a plain line between them. A mention is outlined as well as
	/// tinted: the tint alone can pass for the reader's own.
	func bubbleStyle(for line: TranscriptRow) -> TranscriptShapeStyle? {
		let controller = themeStore
		guard controller.theme.layout == .bubbles, line.nickname?.isEmpty == false, line.lineType != .action else { return nil }
		let palette = controller.theme.palette
		if line.body.isHighlight {
			return TranscriptShapeStyle(
				fill: themeColor(palette.highlightBackground),
				stroke: themeColor(palette.link).withAlphaComponent(0.55)
			)
		}
		let pair = line.memberType == .localUser ? palette.bubbleOutgoing : palette.bubbleIncoming
		return TranscriptShapeStyle(fill: themeColor(pair), stroke: nil)
	}

	func lineAttributes(for line: TranscriptRow) -> [NSAttributedString.Key: Any] {
		var attributes: [NSAttributedString.Key: Any] = [
			.transcriptLineNumber: line.lineNumber,
			.transcriptLineType: line.lineType,
			.transcriptMessageIdentifier: line.messageIdentifier ?? "",
			.transcriptExcerpt: line.body.plainText,
		]
		/* Carried by every run of the line, so a right-click anywhere in a
		 message — its timestamp, its body, a reaction — can name its author. */
		if let nickname = line.nickname, nickname.isEmpty == false {
			attributes[.transcriptLineNickname] = nickname
		}
		if let pack = line.xdccPack {
			attributes[.transcriptXDCCPack] = pack
		}
		return attributes
	}

	func append(
		_ inlineImage: CachedTranscriptImage,
		to result: NSMutableAttributedString,
		paragraph: NSParagraphStyle
	) {
		let image = inlineImage.image
		let maximumWidth = TranscriptMetrics.inlineImageMaximumWidth(forTextViewWidth: textView.bounds.width)
		renderedInlineImageWidth = maximumWidth
		let maxSize = NSSize(width: maximumWidth, height: TranscriptMetrics.inlineImageBox.height)
		let size = inlineImage.originalSize
		let scale = min(1, maxSize.width / size.width, maxSize.height / size.height)
		image.size = NSSize(width: size.width * scale, height: size.height * scale)
		/* An image with no description is a blank to anyone who cannot see it;
		 the address it came from is the one thing always known about it. */
		let description = String(localized: .Transcript.imageAccessibility(inlineImage.sourceURL.absoluteString))
		image.accessibilityDescription = description
		let attachmentString = NSMutableAttributedString(string: "\n")
		attachmentString.append(NSAttributedString(attachment: inlineImage.attachment))
		attachmentString.addAttributes([
			.paragraphStyle: paragraph,
			.accessibilityCustomText: [description],
			.toolTip: inlineImage.sourceURL.absoluteString,
			.transcriptInlineImage: inlineImage.sourceURL.absoluteString,
		], range: NSRange(location: 0, length: attachmentString.length))
		result.append(attachmentString)
	}

	func resolved(_ color: TranscriptRunColor?) -> NSColor? {
		switch color {
		case let .palette(index):
			guard NSColor.formatterColors.indices.contains(index) else { return nil }
			return NSColor.formatterColors[index]
		case let .rgb(components):
			return components.color
		case nil:
			return nil
		}
	}
}

extension TranscriptView {
	/// The theme's font at this view's text scale. Every attribute run starts
	/// from it, so the scale is applied once, here.
	func effectiveFont(_ controller: ThemeStore) -> NSFont {
		controller.scaledFont(scale: textScale)
	}
}
