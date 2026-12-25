// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The uploads of the conversation on screen, above its message field, and the
/// offer to upload a long paste instead of sending it.
struct FileUploadTray: View {
	let uploads: FileUploads
	let offer: LongPasteOffer
	/// The conversation on screen.
	let itemID: String?
	let acceptOffer: () -> Void

	/// An upload the sheet is asking about has no row.
	private var shown: [FileUploads.Upload] {
		uploads.uploads.filter { $0.conversation == itemID && $0.phase != .confirming }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: UISpacing.tight) {
			ForEach(shown) { upload in
				FileUploadRow(
					upload: upload,
					retry: { uploads.retry(upload.id) },
					cancel: { uploads.cancel(upload.id) }
				)
			}
			if offer.isOffered(in: itemID) {
				offerRow
			}
		}
	}

	private var offerRow: some View {
		HStack(spacing: UISpacing.regular) {
			Text(.FileUpload.offerText)
				.font(.subheadline)
				.foregroundStyle(.secondary)
			Spacer(minLength: UISpacing.regular)
			Button(.FileUpload.offerUpload, action: acceptOffer)
				.accessibilityIdentifier(AccessibilityIdentifier.fileUploadOfferText)
			Button(.FileUpload.dismiss, action: offer.withdraw)
				.accessibilityIdentifier(AccessibilityIdentifier.fileUploadOfferDismiss)
		}
		.controlSize(.small)
		.fileUploadRowSurface()
	}
}

private struct FileUploadRow: View {
	let upload: FileUploads.Upload
	let retry: () -> Void
	let cancel: () -> Void

	var body: some View {
		HStack(spacing: UISpacing.regular) {
			VStack(alignment: .leading, spacing: UISpacing.tight) {
				title
					.font(.subheadline)
					.lineLimit(1)
					.truncationMode(.middle)
				switch upload.phase {
				case .preparing:
					ProgressView()
						.progressViewStyle(.linear)
						.accessibilityHidden(true)
				case let .uploading(fraction):
					ProgressView(value: fraction)
						.accessibilityLabel(title)
				case let .failed(error):
					Text(verbatim: error.message)
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier(AccessibilityIdentifier.fileUploadRowError)
				case .waiting, .confirming:
					EmptyView()
				}
			}
			Spacer(minLength: UISpacing.regular)
			if upload.files.count > 1 {
				Text(.FileUpload.rowPosition(min(upload.sentCount + 1, upload.files.count), upload.files.count))
					.font(.caption)
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			buttons
		}
		.controlSize(.small)
		.fileUploadRowSurface()
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(AccessibilityIdentifier.fileUploadRow)
	}

	private var title: Text {
		guard let name = upload.currentFile?.name else {
			return if case .failed = upload.phase {
				Text(.FileUpload.rowPreparationFailed)
			} else {
				Text(.FileUpload.rowPreparing)
			}
		}
		return switch upload.phase {
		case .failed: Text(.FileUpload.rowFailed(name))
		case .waiting: Text(.FileUpload.rowWaiting(name))
		default: Text(.FileUpload.rowUploading(name))
		}
	}

	@ViewBuilder private var buttons: some View {
		if case let .failed(error) = upload.phase {
			if error.canRetry {
				Button(.FileUpload.tryAgain, action: retry)
					.accessibilityIdentifier(AccessibilityIdentifier.fileUploadRowRetry)
			}
			Button(.FileUpload.dismiss, action: cancel)
				.accessibilityIdentifier(AccessibilityIdentifier.fileUploadRowDismiss)
		} else {
			Button(action: cancel) { Text(PromptStrings.Action.cancel) }
				.accessibilityIdentifier(AccessibilityIdentifier.fileUploadRowCancel)
		}
	}
}

private extension View {
	func fileUploadRowSurface() -> some View {
		padding(.horizontal, UISpacing.wide)
			.padding(.vertical, UISpacing.snug)
			.frame(minHeight: InputBarLayout.replyBannerHeight)
			.inputAccessorySurface()
	}
}
