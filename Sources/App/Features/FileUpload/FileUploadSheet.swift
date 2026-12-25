// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol
import SwiftUI

/** Asks before files leave this Mac.

 It names the host the files go to and the account that signs in there every
 time, and there is no way to stop it asking. */
@MainActor
final class FileUploadSheet: SheetSession {
	let uploadID: FileUploads.Upload.ID
	private let uploads: FileUploads
	private var isConfirmed = false

	init?(upload: FileUploads.Upload, uploads: FileUploads, window: MainWindow) {
		guard let destination = upload.destination else { return nil }
		uploadID = upload.id
		self.uploads = uploads
		super.init(window: window)
		setContent(FileUploadSheetView(
			// Asked again part-way, it names what is left to send.
			files: Array(upload.files.dropFirst(upload.sentCount)),
			destination: destination,
			conversationName: upload.conversationName,
			confirm: { [weak self] in self?.submit() },
			cancel: { [weak self] in self?.cancel() }
		))
	}

	override func submit() {
		isConfirmed = true
		super.submit()
		uploads.confirm(uploadID)
	}

	override func sheetDidEnd() {
		guard isConfirmed == false else { return }
		uploads.cancel(uploadID)
	}
}

struct FileUploadSheetView: View {
	let files: [StagedUpload]
	let destination: FileUploadDestination
	let conversationName: String
	let confirm: () -> Void
	let cancel: () -> Void

	var body: some View {
		VStack(spacing: 0) {
			SheetHeading(
				.FileUpload.sheetTitle(destination.address.displayHost),
				subtitle: Text(.FileUpload.linkTarget(conversationName))
			)

			Form {
				Section {
					LabeledContent(.FileUpload.fileHost) {
						// Never cut: the end of the name says whose host it is.
						Text(verbatim: destination.address.displayHost)
							.fixedSize(horizontal: false, vertical: true)
							.textSelection(.enabled)
							.accessibilityIdentifier(AccessibilityIdentifier.fileUploadHost)
					}
					LabeledContent(.FileUpload.account) {
						if let account = destination.account {
							Text(verbatim: account.name)
								.textSelection(.enabled)
						} else {
							Text(.FileUpload.accountNone)
								.foregroundStyle(.secondary)
						}
					}
					if destination.isOtherHost {
						warning(Text(.FileUpload.warningOtherHost(destination.chatHost)))
						if destination.account != nil {
							warning(Text(.FileUpload.warningSignIn))
						}
					}
					switch destination.chatSecurity {
					case .plaintext: warning(Text(.FileUpload.warningUnencrypted))
					case .unverified: warning(Text(.FileUpload.warningUnverified))
					case .verified: EmptyView()
					}
				}

				Section {
					ForEach(files) { file in
						FileUploadSheetRow(file: file)
					}
				} footer: {
					Text(.FileUpload.publicNote)
				}
			}
			.formStyle(.grouped)

			/* Return is left out. The sheet appears once the copies are made,
			 which can be while the reader is typing a message. */
			SheetActions(
				confirmTitle: Text(.FileUpload.upload),
				confirmShortcut: nil,
				confirmIdentifier: AccessibilityIdentifier.fileUploadConfirm,
				cancelIdentifier: AccessibilityIdentifier.fileUploadCancel,
				confirm: confirm,
				cancel: cancel
			)
		}
		.sheetFrame(.regular, minHeight: 300, idealHeight: 420)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(AccessibilityIdentifier.fileUploadSheet)
	}

	private func warning(_ text: Text) -> some View {
		Label {
			text.fixedSize(horizontal: false, vertical: true)
		} icon: {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(.yellow)
		}
	}
}

private struct FileUploadSheetRow: View {
	private static let previewSide: CGFloat = 48

	let file: StagedUpload

	var body: some View {
		VStack(alignment: .leading, spacing: UISpacing.tight) {
			HStack(spacing: UISpacing.regular) {
				icon
				VStack(alignment: .leading, spacing: UISpacing.tight) {
					Text(verbatim: file.name)
						.lineLimit(1)
						.truncationMode(.middle)
						.help(file.name)
					Text(verbatim: LocalizedByteCount.formatted(UInt64(clamping: file.byteCount)))
						.font(.callout)
						.foregroundStyle(.secondary)
				}
			}
			if case let .text(text) = file.preview, text.isEmpty == false {
				Text(verbatim: text)
					.font(.system(.caption, design: .monospaced))
					.foregroundStyle(.secondary)
					.lineLimit(4)
					.truncationMode(.tail)
			}
			if file.locationMayRemain {
				Label(.FileUpload.locationMayRemain, systemImage: "location")
					.font(.callout)
					.foregroundStyle(.secondary)
			}
		}
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder private var icon: some View {
		if case let .image(data) = file.preview, let image = NSImage(data: data) {
			Image(nsImage: image)
				.resizable()
				.scaledToFit()
				.frame(width: Self.previewSide, height: Self.previewSide)
				.accessibilityHidden(true)
		} else {
			Image(systemName: "doc")
				.font(.title2)
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
		}
	}
}
