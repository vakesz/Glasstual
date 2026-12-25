// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

// MARK: - Asking the sender to resume

extension DCCFileTransfer {
	/// Asks the sender to leave out the first `position` bytes, which are here
	/// already.
	func requestResume(at position: UInt64) {
		let run = negotiation.runID
		negotiation.resumeRequestTimeout = Task { [weak self] in
			do { try await Task.sleep(for: FileTransferLimits.resumeAcceptTimeout) } catch { return }
			guard let self, Task.isCancelled == false else { return }
			resumeTimeoutExpired(for: run)
		}
		enter(.negotiating(.awaitingResumeAccept))
		session?.directConnections.sendFileResume(
			peerNickname,
			port: negotiatedPort ?? 0,
			filename: wireFilename,
			filesize: position,
			token: token
		)
	}

	func didReceiveResumeAccept(_ position: UInt64) {
		/* An accept is only ever an answer to a resume this transfer asked for.
		 One that arrives at any other moment would move the offset into a file
		 nothing has claimed. */
		guard role.isSender == false, phase == .negotiating(.awaitingResumeAccept) else { return }
		negotiation.resumeRequestTimeout?.cancel()
		negotiation.resumeRequestTimeout = nil

		guard position > 0, position <= totalFilesize, position == processedFilesize else {
			close(with: .invalidResumePosition, retry: .restart)
			return
		}
		openTransfer()
	}

	/** What the RESUME wait does when it runs out.

	 Cancellation is not the only way the wait becomes stale. The transfer may
	 have been stopped and started again during the sleep, so the accept it is
	 waiting on belongs to a newer run; or the `DCC ACCEPT` may have arrived and
	 moved the transfer on. Either way there is nothing left for the timeout to
	 fail.

	 A step of its own so that the guards can be exercised without waiting out a
	 real timeout.

	 - Parameter run: The run the wait was started for.
	 - Returns: Whether the timeout closed the transfer. */
	@discardableResult
	func resumeTimeoutExpired(for run: UUID) -> Bool {
		guard negotiation.runID == run, phase == .negotiating(.awaitingResumeAccept) else { return false }
		negotiation.resumeRequestTimeout = nil
		// The partial stays until a peer is connected to send the file again.
		close(with: .resumeNotAnswered, retry: .restart)
		return true
	}
}

// MARK: - Answering a receiver that wants to resume

extension DCCFileTransfer {
	func didReceiveResumeRequest(_ position: UInt64) {
		guard role.isSender, position > 0, position <= totalFilesize,
		      phase == .negotiating(.waitingForPeer) else { return }
		let run = negotiation.runID
		let transfer = negotiation.transfer
		negotiation.negotiationTask?.cancel()
		negotiation.negotiationTask = Task { [weak self] in
			if let transfer, await transfer.commitResumeOffset(position) == false {
				return
			}
			guard let self, isCurrent(run) else { return }
			processedFilesize = position
			session?.directConnections.sendFileResumeAccept(
				peerNickname,
				port: negotiatedPort ?? 0,
				filename: wireFilename,
				filesize: position,
				token: token
			)
		}
	}
}
