// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import os

/// The send queue, the one task that empties it, and the pacing it keeps to.
extension ConnectionHost {
	func send(_ data: Data, bypassQueue: Bool) {
		guard client != nil, acceptsLines else {
			ConnectionHostLog.connection.error("Cannot send data while disconnected")

			return
		}

		sendQueue.append(data, bypassingFloodControl: bypassQueue)
		startWriterIfNeeded()
	}

	func clearSendQueue() {
		sendQueue.removeAll()
	}

	/// Registration is over, so the window applies from here, starting empty:
	/// registration traffic had its own budget.
	func enforceFloodControl() {
		guard !floodControlEnforced else { return }
		floodControlWindow.reset()
		floodControlEnforced = true
		startWriterIfNeeded()
	}

	/// Ends sending for good. Closing and the disconnect that follows both run
	/// it, and the second time finds nothing left to do.
	func stopSending() {
		writerTask?.cancel()
		writerTask = nil
		floodControlTask?.cancel()
		floodControlTask = nil

		clearSendQueue()
	}

	/// Lines handed over while the connection is still being made wait for it.
	private var acceptsLines: Bool {
		switch phase {
		case .connecting, .connected: true
		case .idle, .closing, .finished: false
		}
	}

	private var isConnected: Bool {
		if case .connected = phase {
			true
		} else {
			false
		}
	}

	func startWriterIfNeeded() {
		guard writerTask == nil, isConnected, let socket, sendQueue.isEmpty == false else { return }
		// Only this task waits for network writes. Command and event drains stay live.
		writerTask = Task { [weak self] in
			await self?.drainWrites(to: socket)
		}
	}

	/** Writes queued lines, one at a time, until the queue is empty or flood
	 control holds the next one back.

	 There is one of these at a time, so a line taken off the queue is the only
	 one in flight, and closing the connection cancels it. */
	private func drainWrites(to socket: ConnectionSocket) async {
		while Task.isCancelled == false, isConnected, sendQueue.isEmpty == false {
			/* Only enforced, queued lines count against the window: PONG and QUIT
			 bypass it, and registration traffic goes out before it applies. */
			let paced = floodControlEnforced && sendQueue.firstBypassesFloodControl == false
			if paced, floodControlWindow.admits(at: .now) == false {
				scheduleFloodControlWake()
				break
			}
			guard let data = sendQueue.takeFirst() else { break }
			if paced {
				floodControlWindow.record(at: .now)
			}
			await socket.write(data)
		}

		// A cancelled drain has already been let go of.
		guard Task.isCancelled == false else { return }
		writerTask = nil
	}

	/// Restarts the writer once the window has room again. One wake at a time,
	/// and only while flood control holds lines back.
	private func scheduleFloodControlWake() {
		guard floodControlTask == nil, let deadline = floodControlWindow.nextAdmission() else { return }

		floodControlTask = Task { [weak self] in
			try? await Task.sleep(until: deadline, clock: .continuous)

			guard Task.isCancelled == false, let self else { return }

			await floodControlWindowOpened()
		}
	}

	private func floodControlWindowOpened() {
		floodControlTask = nil

		startWriterIfNeeded()
	}
}
