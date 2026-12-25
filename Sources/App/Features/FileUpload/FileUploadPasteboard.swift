// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// What a pasteboard holds that the message field could take.
nonisolated struct PasteboardKinds: OptionSet, Sendable {
	let rawValue: Int

	static let text = Self(rawValue: 1 << 0)
	static let files = Self(rawValue: 1 << 1)
	static let image = Self(rawValue: 1 << 2)
}

/** What a pasteboard holds that could be uploaded.

 Copied files bring their names along as text, so files come before text. An
 image with text beside it, such as cells of a spreadsheet, is pasted as the
 text. */
@MainActor
enum FileUploadPasteboard {
	static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

	static func kinds(on pasteboard: NSPasteboard) -> PasteboardKinds {
		var kinds: PasteboardKinds = []
		if pasteboard.string(forType: .string)?.isEmpty == false {
			kinds.insert(.text)
		}
		if pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
			kinds.insert(.files)
		}
		if pasteboard.availableType(from: imageTypes) != nil {
			kinds.insert(.image)
		}
		return kinds
	}

	/// The files on `pasteboard`, or its image when there is no text beside it.
	static func sources(on pasteboard: NSPasteboard) -> [FileUploadSource] {
		let kinds = kinds(on: pasteboard)
		if kinds.contains(.files) {
			let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
			return (urls ?? []).map(FileUploadSource.file)
		}
		guard kinds.contains(.text) == false, let type = pasteboard.availableType(from: imageTypes),
		      let data = pasteboard.data(forType: type)
		else { return [] }
		return [.image(data)]
	}
}
