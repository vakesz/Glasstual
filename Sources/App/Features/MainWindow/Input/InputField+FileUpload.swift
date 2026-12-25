// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// What the message field does with files and long text, supplied by the window.
struct InputFieldUploads {
	/// Whether files put into the field can be uploaded now.
	let isAvailable: () -> Bool
	let start: ([FileUploadSource]) -> Void
	/// Hears the text a paste put into the field.
	let didPaste: (String) -> Void
}

/// Pasting and dropping files into the message field. Where the server takes
/// no files, the field does with them what a text view does.
extension InputField {
	override func paste(_ sender: Any?) {
		if startUpload(from: .general) {
			return
		}
		let start = selectedRange().location
		super.paste(sender)
		let end = selectedRange().location
		if end > start {
			uploads?.didPaste((string as NSString).substring(with: NSRange(location: start, length: end - start)))
		}
	}

	override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
		super.acceptableDragTypes + FileUploadPasteboard.imageTypes
	}

	override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
		uploadOperation(for: sender) ?? super.draggingEntered(sender)
	}

	override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
		uploadOperation(for: sender) ?? super.draggingUpdated(sender)
	}

	override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
		if startUpload(from: sender.draggingPasteboard) {
			return true
		}
		// An image alone is nothing the field could hold.
		guard FileUploadPasteboard.kinds(on: sender.draggingPasteboard) != .image else { return false }
		return super.performDragOperation(sender)
	}

	/// The operation of a drag that uploads or is refused, and nil for one the
	/// text view decides about.
	private func uploadOperation(for sender: any NSDraggingInfo) -> NSDragOperation? {
		let kinds = FileUploadPasteboard.kinds(on: sender.draggingPasteboard)
		if kinds.contains(.files), uploads?.isAvailable() == true {
			return .copy
		}
		guard kinds == .image else { return nil }
		return uploads?.isAvailable() == true ? .copy : []
	}

	private func startUpload(from pasteboard: NSPasteboard) -> Bool {
		guard let uploads, uploads.isAvailable() else { return false }
		let sources = FileUploadPasteboard.sources(on: pasteboard)
		guard sources.isEmpty == false else { return false }
		uploads.start(sources)
		return true
	}
}
