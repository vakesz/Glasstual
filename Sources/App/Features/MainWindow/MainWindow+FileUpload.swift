// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import SwiftUI

/// Uploading what is put into the message field, and what comes of it.
extension MainWindow {
	func connectFileUploads() {
		inputTextField.uploads = InputFieldUploads(
			isAvailable: { [weak self] in FileUploads.isAvailable(in: self?.selectedItem) },
			start: { [weak self] sources in self?.startUpload(sources) },
			didPaste: { [weak self] text in
				guard let self else { return }
				pasteOffer.consider(text, pastedInto: inputTextField, in: selectedItem)
			}
		)
	}

	/// Uploads the long paste on offer. It stays in the field until its link is there.
	func acceptPasteOffer() {
		guard let text = pasteOffer.text, pasteOffer.isOffered(in: selectedItem?.uniqueIdentifier) else { return }
		pasteOffer.withdraw()
		startUpload([.text(text)], replacing: text)
		inputTextField.focus()
	}

	private func startUpload(_ sources: [FileUploadSource], replacing text: String? = nil) {
		guard let selectedConversation else { return }
		uploads.start(sources, in: selectedConversation, replacing: text)
	}

	func askToUpload(_ upload: FileUploads.Upload) {
		FileUploadSheet(upload: upload, uploads: uploads, window: self)?.startSheet()
	}

	func closeUploadQuestion(_ id: FileUploads.Upload.ID) {
		sheetModel.closeSheets { ($0 as? FileUploadSheet)?.uploadID == id }
	}

	/// The link of an uploaded file, for the reader to send.
	func addUploadedLink(_ link: URL, to conversation: String, replacing text: String?) {
		if let text {
			inputDrafts.remove(text, from: conversation)
		}
		inputDrafts.append(link.absoluteString, to: conversation)
		AccessibilityNotification.Announcement(String(localized: .FileUpload.linkAdded)).post()
	}
}
