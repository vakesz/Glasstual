// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// Which way a transfer runs.
nonisolated enum FileTransferDirection: Sendable {
	case incoming
	case outgoing

	/// The line under a running transfer's progress bar.
	func progressNotice(
		processedSize: String,
		totalSize: String,
		speed: String,
		peerNickname: String,
		timeRemaining: String?
	) -> String {
		let resource: LocalizedStringResource = switch (self, timeRemaining) {
		case let (.incoming, timeRemaining?):
			.FileTransfer.ofSReceivedFromRemaining(processedSize, totalSize, speed, peerNickname, timeRemaining)
		case (.incoming, nil):
			.FileTransfer.ofSReceived(processedSize, totalSize, speed, peerNickname)
		case let (.outgoing, timeRemaining?):
			.FileTransfer.ofSSentToRemaining(processedSize, totalSize, speed, peerNickname, timeRemaining)
		case (.outgoing, nil):
			.FileTransfer.ofSSent(processedSize, totalSize, speed, peerNickname)
		}

		return String(localized: resource)
	}
}

extension FileTransferRole {
	var direction: FileTransferDirection {
		isSender ? .outgoing : .incoming
	}
}

/** Everything one row of the transfer list draws, settled once per redraw.

 A row shows sizes, a speed and a time remaining, all of which are the same
 numbers said in the reader's language rather than anything the transfer itself
 keeps. Working them out here means the row's `body` reads them instead of
 formatting them. */
struct FileTransferRowPresentation {
	enum Progress: Equatable {
		case hidden
		case indeterminate
		case determinate(value: UInt64, total: UInt64)
	}

	let filename: String
	let totalSize: String
	/// How much has arrived so far, written the way the row's sizes are. The
	/// accessibility value reads it, so it is not a raw byte count.
	let processedSize: String
	let status: String
	let progress: Progress
	/// The lock a secure transfer draws beside its name; `nil` for a plain one.
	let security: Security?
	/// "Requested · Pack #5" for an offer that answered the user's XDCC
	/// request; `nil` for any other.
	let requestedBadge: String?

	/// What a secure transfer's lock says.
	struct Security: Equatable {
		let indicator: DCCSecurityIndicator
		let accessibilityLabel: String
		/// The protocol, cipher suite and fingerprint, once connected.
		let details: String

		init(indicator: DCCSecurityIndicator, session: DCCSecureSessionInfo?) {
			self.indicator = indicator
			accessibilityLabel = switch indicator {
			case .pending: String(localized: .FileTransfer.secureIndicatorPending)
			case .verified: String(localized: .FileTransfer.secureIndicatorVerified)
			case .unverified: String(localized: .FileTransfer.secureIndicatorUnverified)
			}
			details = switch (session, session?.peer) {
			case let (session?, peer?):
				String(localized: .FileTransfer.secureTransferDetailsVerified(
					session.protocolName, session.cipherSuiteName, peer.fingerprint.formatted
				))
			case let (session?, nil):
				String(localized: .FileTransfer.secureTransferDetailsUnverified(session.protocolName, session.cipherSuiteName))
			case (nil, _):
				accessibilityLabel
			}
		}
	}

	init(transfer: DCCFileTransfer) {
		filename = transfer.filename
		security = DCCSecurityIndicator(isSecure: transfer.security == .secure, session: transfer.secureSession)
			.map { Security(indicator: $0, session: transfer.secureSession) }
		requestedBadge = switch transfer.origin {
		case .offer: nil
		case let .xdcc(_, pack?): String(localized: .FileTransfer.requestedPackBadge(String(pack)))
		case .xdcc(_, nil): String(localized: .FileTransfer.requestedListBadge)
		}
		totalSize = LocalizedByteCount.formatted(transfer.totalFilesize)
		processedSize = LocalizedByteCount.formatted(transfer.processedFilesize)
		progress = switch transfer.phase {
		case .negotiating(.connecting):
			.indeterminate
		case .transferring:
			.determinate(value: transfer.processedFilesize, total: transfer.totalFilesize)
		case .stopped, .negotiating, .awaitingCertificate, .failed, .complete:
			.hidden
		}
		status = transfer.phase.notice(role: transfer.role, peerNickname: transfer.peerNickname)
			?? Self.activeStatus(for: transfer, processedSize: processedSize, totalSize: totalSize)
	}

	private static func activeStatus(
		for transfer: DCCFileTransfer,
		processedSize: String,
		totalSize: String
	) -> String {
		let currentSpeed = averageSpeed(transfer.speedRecords)
		let speed = LocalizedByteCount.formatted(currentSpeed)
		let timeRemaining: String? = if currentSpeed > 0,
		                                transfer.processedFilesize < transfer.totalFilesize
		{
			timeRemainingDescription(
				for: TimeInterval((transfer.totalFilesize - transfer.processedFilesize) / currentSpeed)
			)
		} else {
			nil
		}

		return transfer.role.direction.progressNotice(
			processedSize: processedSize,
			totalSize: totalSize,
			speed: speed,
			peerNickname: transfer.peerNickname,
			timeRemaining: timeRemaining
		)
	}

	private static func averageSpeed(_ records: [UInt64]) -> UInt64 {
		guard records.isEmpty == false else { return 0 }
		return records.reduce(0) { $0.addingSaturating($1) } / UInt64(records.count)
	}

	private static func timeRemainingDescription(for interval: TimeInterval) -> String? {
		guard interval > 0 else { return nil }

		return DateFormatting.humanReadable(
			interval,
			shortValue: true,
			fields: [.day, .hour, .minute, .second]
		)
	}
}
