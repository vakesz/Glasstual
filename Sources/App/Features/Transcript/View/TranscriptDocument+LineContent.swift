// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** Edits to what a held line says or draws: its delivery, redaction, reactions,
 markers and inline images. None of them moves a line, and each answers with the
 lines the caller has to redraw. */
extension TranscriptDocument {
	/// Applies a delivery receipt. `true` when the line exists and the caller
	/// has to redraw it.
	mutating func updateDelivery(_ update: TranscriptDeliveryUpdate) -> Int? {
		guard let index = index(ofLine: update.lineNumber) else { return nil }
		editLine(at: index) { $0 = update.applying(to: $0) }
		if update.replacement != nil {
			setInlineMedia(nil, forLine: update.lineNumber)
		}
		return index
	}

	/// Replaces every line that carries `messageIdentifier` with the deleted
	/// placeholder, and answers with the indices the caller has to redraw. A
	/// line that is already the placeholder is left alone.
	mutating func redactMessage(messageIdentifier: String, placeholder: String) -> [Int] {
		var changed: [Int] = []
		for ordinal in messageLineOrdinals[MessageIdentifierKey(messageIdentifier)] ?? [] {
			let index = ordinal - firstLineOrdinal
			guard lines.indices.contains(index),
			      lines[index].lineType != .redacted || lines[index].body.plainText != placeholder
			else { continue }
			editLine(at: index) { $0.redact(placeholder: placeholder) }
			setInlineMedia(nil, forLine: lines[index].lineNumber)
			changed.append(index)
		}
		return changed
	}

	/// Gives every line that carries `messageIdentifier` these reactions, and
	/// answers with the indices the caller has to redraw. A redacted line
	/// carries none: its message is gone.
	mutating func setReactions(_ reactions: ReactionsByEmoji, messageIdentifier: String) -> [Int] {
		var changed: [Int] = []
		for ordinal in messageLineOrdinals[MessageIdentifierKey(messageIdentifier)] ?? [] {
			let index = ordinal - firstLineOrdinal
			guard lines.indices.contains(index), lines[index].lineType != .redacted,
			      lines[index].reactions != reactions
			else { continue }
			editLine(at: index) { $0.reactions = reactions }
			changed.append(index)
		}
		return changed
	}

	/** Moves the unread boundary, and answers with the indices to redraw.

	 `caption` is the marker's text, which the caller reads from the catalog. */
	mutating func setUnreadMarker(_ mark: UnreadMarker, caption: String) -> [Int] {
		var changed: [Int] = []
		for index in lines.indices where lines[index].markers.contains(where: \.isUnread) {
			editLine(at: index) { $0.markers.removeAll(where: \.isUnread) }
			changed.append(index)
		}
		let target: Int? = switch mark {
		case .none: nil
		case .latest: lines.indices.last
		/* A line the buffer no longer holds is one it has already trimmed, and
		 it only ever trims the oldest: everything on screen arrived after the
		 line the reader stopped at, so the boundary belongs above all of it.
		 A conversation opened unseen carries its marker the same way. */
		case let .line(identifier): index(ofLine: identifier) ?? lines.indices.first
		case let .before(identifier): index(ofLine: identifier)
		case let .after(date): lines.firstIndex { $0.receivedAt >= date && $0.lineType.isConversation }
		}
		if let target {
			editLine(at: target) { $0.markers.insert(.unread(caption), at: 0) }
			if changed.contains(target) == false {
				changed.append(target)
			}
		}
		return changed.sorted()
	}

	/// Gives the line at `index` the date marker `caption`, or none. `true`
	/// when that changed the line and the caller has to redraw it.
	mutating func setContinuesGroup(_ continues: Bool, at index: Int) -> Bool {
		guard lines[index].continuesGroup != continues else { return false }
		editLine(at: index) { $0.continuesGroup = continues }
		return true
	}

	mutating func setDateMarker(_ caption: String?, at index: Int) -> Bool {
		var changed = false
		editLine(at: index) { changed = $0.setDateMarker(caption) }
		return changed
	}

	/// Records a decoded image against the line that asked for it, in place of
	/// the placeholder that stood for it. `nil` when the line has already been
	/// trimmed, or already carries this image.
	mutating func addInlineImage(_ image: CachedTranscriptImage, to lineNumber: String) -> Int? {
		guard let index = index(ofLine: lineNumber), lines[index].lineNumber == lineNumber else { return nil }
		var media = inlineMedia[lineNumber] ?? []
		if let existing = media.firstIndex(where: { $0.linkIdentifier == image.linkIdentifier }) {
			guard media[existing].placeholder != nil else { return nil }
			media[existing] = .image(image)
		} else {
			media.append(.image(image))
		}
		setInlineMedia(media, forLine: lineNumber)
		return index
	}

	/// Records a placeholder for a link whose image waits for the reader. `nil`
	/// when the line has been trimmed, or already draws something for the link.
	mutating func addInlineImagePlaceholder(_ placeholder: TranscriptInlineImagePlaceholder) -> Int? {
		let lineNumber = placeholder.key.lineNumber
		guard let index = index(ofLine: lineNumber), lines[index].lineNumber == lineNumber else { return nil }
		var media = inlineMedia[lineNumber] ?? []
		guard media.contains(where: { $0.linkIdentifier == placeholder.key.linkIdentifier }) == false else { return nil }
		media.append(.placeholder(placeholder))
		setInlineMedia(media, forLine: lineNumber)
		return index
	}

	/// The placeholder `key` names, while the line still draws one there.
	func inlineImagePlaceholder(_ key: TranscriptInlineImagePlaceholder.Key) -> TranscriptInlineImagePlaceholder? {
		inlineMedia[key.lineNumber]?.lazy.compactMap(\.placeholder).first { $0.key == key }
	}

	/// Moves a placeholder to `state`, and answers with the index of the line
	/// to redraw; `nil` when there is no such placeholder or nothing changed.
	mutating func setInlineImagePlaceholderState(
		_ state: TranscriptInlineImagePlaceholder.State,
		for key: TranscriptInlineImagePlaceholder.Key
	) -> Int? {
		guard let index = index(ofLine: key.lineNumber), var media = inlineMedia[key.lineNumber],
		      let position = media.firstIndex(where: { $0.placeholder?.key == key }),
		      var placeholder = media[position].placeholder, placeholder.state != state
		else { return nil }
		placeholder.state = state
		media[position] = .placeholder(placeholder)
		setInlineMedia(media, forLine: key.lineNumber)
		return index
	}

	/// Takes a placeholder away, and answers with the index of the line to
	/// redraw; `nil` when there is no such placeholder.
	mutating func removeInlineImagePlaceholder(_ key: TranscriptInlineImagePlaceholder.Key) -> Int? {
		guard let index = index(ofLine: key.lineNumber), var media = inlineMedia[key.lineNumber],
		      let position = media.firstIndex(where: { $0.placeholder?.key == key })
		else { return nil }
		media.remove(at: position)
		setInlineMedia(media, forLine: key.lineNumber)
		return index
	}
}
