// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Where a transfer is between its offer and its end.
nonisolated enum FileTransferPhase: Equatable, Sendable {
	/// What a negotiation is waiting for.
	enum Step: Sendable {
		/// The file, the port or this Mac's address.
		case preparing
		/// The sender's answer to a RESUME.
		case awaitingResumeAccept
		/// The peer, who has been told where this side can be reached.
		case waitingForPeer
		/// The connection this side dialled.
		case connecting
	}

	/// How the next attempt at a failed transfer begins.
	enum Retry: Sendable {
		/// Where the last one stopped.
		case resume
		/// At the first byte, because the peer would not resume.
		case restart
	}

	/// Not started, or stopped by the user.
	case stopped
	case negotiating(Step)
	/// The handshake of a secure connection waits for the user to decide about
	/// the peer's certificate. The negotiation then goes on where it was.
	case awaitingCertificate(during: Step)
	case transferring
	case failed(FileTransferFailure, retry: Retry)
	case complete(DCCTransfer.Completion)
}

extension FileTransferPhase {
	/// Bytes are moving right now.
	var isActive: Bool {
		self == .transferring
	}

	/// The two ends are still agreeing how to reach each other. No byte of the
	/// file has crossed yet, but the transfer is under way.
	var isNegotiating: Bool {
		switch self {
		case .negotiating, .awaitingCertificate: true
		case .stopped, .transferring, .failed, .complete: false
		}
	}

	/// Whether the transfer is spending resources: a slot against the receiver
	/// limit, room on the destination volume, a tick of the maintenance timer.
	var isRunning: Bool {
		isActive || isNegotiating
	}

	/// The transfer reached an answer. `stopped` is not one: it is a transfer
	/// that has not been started.
	var isFinished: Bool {
		isComplete || isFailed
	}

	var isComplete: Bool {
		if case .complete = self {
			true
		} else {
			false
		}
	}

	var isFailed: Bool {
		if case .failed = self {
			true
		} else {
			false
		}
	}

	/// The transfer is idle, and may be started or tried again.
	var canStart: Bool {
		self == .stopped || isFailed
	}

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
