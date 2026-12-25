// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension FileTransferPhase {
	/** How the phase reads in the transfer's row, or `nil` while bytes are
	 moving, which the row describes by their progress.

	 Every step between Start and the first byte — mapping a port, working out
	 this Mac's address, reserving the file — is one wait from the user's side,
	 so they share one text. */
	func notice(role: FileTransferRole, peerNickname: String) -> String? {
		let resource: LocalizedStringResource
		switch self {
		case .transferring:
			return nil
		case let .failed(failure, _):
			return failure.message(peerNickname: peerNickname)
		case .stopped:
			resource = role.isSender
				? .FileTransfer.transferToIsStopped(peerNickname)
				: .FileTransfer.transferFromIsStopped(peerNickname)
		case .negotiating(.preparing):
			resource = .FileTransfer.preparingTheTransfer
		case .negotiating(.awaitingResumeAccept):
			resource = .FileTransfer.transferFromWaitingForResponse(peerNickname)
		case .negotiating(.waitingForPeer):
			resource = role.isSender
				? .FileTransfer.transferToIsReadyWaiting(peerNickname)
				: .FileTransfer.transferFromIsReady(peerNickname)
		case .negotiating(.connecting):
			resource = .FileTransfer.statusWhileConnecting(peerNickname)
		case .awaitingCertificate:
			resource = .FileTransfer.waitingForCertificateDecision(peerNickname)
		case .complete(.unacknowledged):
			resource = .FileTransfer.sentToWithoutAPeerAcknowledgement(peerNickname)
		case .complete(.received), .complete(.acknowledged):
			resource = role.isSender
				? .FileTransfer.transferToIsComplete(peerNickname)
				: .FileTransfer.transferFromIsComplete(peerNickname)
		}
		return String(localized: resource)
	}
}
