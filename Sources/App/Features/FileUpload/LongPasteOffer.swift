// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// The offer to upload a long paste as a text file. The text stays in the
/// message field whatever the reader does with the offer.
@MainActor
@Observable
final class LongPasteOffer {
	private static let lineLimit = 10
	private static let byteLimit = 4000

	private struct Paste {
		let text: String
		let conversation: String
	}

	private var paste: Paste?

	/// The text on offer.
	var text: String? {
		paste?.text
	}

	static func isLong(_ text: String) -> Bool {
		text.utf8.count > byteLimit || text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count > lineLimit
	}

	func isOffered(in itemID: String?) -> Bool {
		paste.map { $0.conversation == itemID } ?? false
	}

	/** Offers `text`, which was just pasted into `field`.

	 Text that may not be stored on this Mac is not offered to a server either,
	 and neither is a paste into text that may not be. */
	func consider(_ text: String, pastedInto field: InputField, in item: ChatItem?) {
		paste = nil
		guard Self.isLong(text), SettingsKeys.Input.offersLongPasteUpload.value, let item, FileUploads.isAvailable(in: item),
		      field.attributedStringValue.isNeverStored == false,
		      DraftEligibility.mustNeverStore(text, reply: field.reply, in: item) == false,
		      DraftEligibility.mustNeverStore(field.string, reply: field.reply, in: item) == false
		else { return }
		paste = Paste(text: text, conversation: item.uniqueIdentifier)
	}

	/// The offer stands only while the text is still there to be replaced.
	func fieldDidChange(_ text: String, in item: ChatItem?) {
		guard let paste else { return }
		if paste.conversation != item?.uniqueIdentifier || text.contains(paste.text) == false {
			withdraw()
		}
	}

	func withdraw() {
		paste = nil
	}
}
