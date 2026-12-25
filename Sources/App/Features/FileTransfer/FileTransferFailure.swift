// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Why a transfer stopped: its connection or its file failed, or the
/// negotiation around them did.
nonisolated enum FileTransferFailure: Equatable, Sendable {
	case transport(DCCTransferError)
	case invalidResumePosition
	case notConnectedToIRC
	/// The peer never answered a RESUME.
	case resumeNotAnswered
	case sourceIPAddressUnknown

	/// What the row says went wrong.
	func message(peerNickname: String) -> String {
		switch self {
		case let .transport(error):
			Self.message(for: error, peerNickname: peerNickname)
		case .invalidResumePosition:
			String(localized: .FileTransfer.transferWithFailedProposedResumePosition(peerNickname))
		case .notConnectedToIRC:
			String(localized: .FileTransfer.transferWithFailedYouAreNot(peerNickname))
		case .resumeNotAnswered:
			String(localized: .FileTransfer.transferWithFailedResumeNotAnswered(peerNickname))
		case .sourceIPAddressUnknown:
			String(localized: .FileTransfer.transferWithFailedUnknownSourceIp(peerNickname))
		}
	}

	/// The secure failures are worded the same for a transfer and a direct chat.
	private static func message(for error: DCCTransferError, peerNickname: String) -> String {
		if let message = ConnectionSafetyStrings.SecureDCC.message(for: error, peer: peerNickname) {
			return message
		}

		let resource: LocalizedStringResource = switch error {
		case .badParameter, .peerCertificateRejected, .peerCertificateRequired, .weakPeerCertificate,
		     .tlsHandshakeFailed, .identityUnavailable:
			.FileTransfer.transferWithFailedCouldNotEstablish(peerNickname)
		case .rejectedPeerAddress:
			.FileTransfer.transferWithFailedUnexpectedAddress(peerNickname)
		case let .interfaceUnavailable(interface):
			.FileTransfer.transferWithFailedInterfaceUnavailable(peerNickname, interface)
		case .connectTimeout:
			.FileTransfer.transferWithFailedNoAnswer(peerNickname)
		case .stalled:
			.FileTransfer.transferWithFailedStalled(peerNickname)
		case .closedByPeer:
			.FileTransfer.transferWithFailedPeerClosed(peerNickname)
		case .noOpenPort:
			.FileTransfer.transferWithFailedThereIsNo(peerNickname)
		case .oversizedTransfer:
			.FileTransfer.transferFromFailedBecauseTheSender(peerNickname)
		case .fileUnreadable:
			.FileTransfer.transferWithFailedCouldNotRead(peerNickname)
		case .fileUnwritable:
			.FileTransfer.transferWithFailedFileHandlerThrew(peerNickname)
		case .storageFull:
			.FileTransfer.transferWithFailedNoSpaceLeft(peerNickname)
		case let .network(description):
			.FileTransfer.transferWithFailed(peerNickname, description)
		}

		return String(localized: resource)
	}
}
