// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// What one waiting XDCC request says in the File Transfers window.
struct XDCCRequestPresentation: Equatable {
	let title: String
	let packDescription: String?
	let status: String

	init(request: XDCCRequest) {
		title = switch request.kind {
		case let .pack(pack): String(localized: .FileTransfer.xdccRequestTitle(String(pack), request.bot))
		case .list: String(localized: .FileTransfer.xdccListRequestTitle(request.bot))
		}
		packDescription = request.packDescription
		status = switch request.status {
		case .sent: String(localized: .FileTransfer.xdccRequestWaiting)
		case let .queued(position?): String(localized: .FileTransfer.xdccRequestPosition(String(position)))
		case .queued(nil): String(localized: .FileTransfer.xdccRequestQueued)
		case .sending: String(localized: .FileTransfer.xdccRequestSending)
		}
	}
}

/// A request still waiting for its bot, with the way to withdraw it.
struct XDCCRequestRow: View {
	let pending: PendingXDCCRequest
	let cancel: () -> Void

	var body: some View {
		let presentation = XDCCRequestPresentation(request: pending.request)

		HStack(spacing: UISpacing.wide) {
			Image(systemName: "arrow.down.circle.dotted")
				.font(.title2)
				.foregroundStyle(.secondary)
				.frame(width: 44)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: UISpacing.tight) {
				Text(verbatim: presentation.title)
					.lineLimit(1)
				if let packDescription = presentation.packDescription {
					Text(verbatim: packDescription)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				Text(verbatim: presentation.status)
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			Spacer()

			// An inline stop button, as a download list draws one on its row.
			Button(.FileTransfer.cancelRequest, systemImage: "xmark.circle.fill", action: cancel)
				.labelStyle(.iconOnly)
				.buttonStyle(.borderless)
				.foregroundStyle(.secondary)
				.help(Text(.FileTransfer.cancelRequest))
				.accessibilityIdentifier(AccessibilityIdentifier.xdccRequestCancel(pending.id.uuidString))
		}
		.padding(.vertical, UISpacing.tight)
		.contextMenu {
			Button(.FileTransfer.cancelRequest, action: cancel)
		}
		.accessibilityElement(children: .combine)
		.accessibilityAction(named: Text(.FileTransfer.cancelRequest), cancel)
		.accessibilityIdentifier(AccessibilityIdentifier.xdccRequestRow(pending.id.uuidString))
	}
}
