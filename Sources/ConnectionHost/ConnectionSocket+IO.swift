// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

extension ConnectionSocket {
	// MARK: - Read & Write

	func read(from connection: TransportConnection, generation: Int) async throws {
		if case let .webSocket(options) = config.transport {
			try await readWebSocket(from: connection, options: options, generation: generation)

			return
		}

		while isOpen {
			let message = try await connection.receive(atMost: Self.maximumDataLength)
			try Task.checkCancellation()
			// A completed read also proves readiness if its state callback is still queued.
			onReady(generation: generation)

			let (content, isComplete) = message

			/* The final bytes (typically an ERROR line with the reason for the
			 disconnect) can arrive together with the EOF. */
			let lines = content.isEmpty ? [] : readIn(content)

			if lines.isEmpty == false {
				try await deliver(lines)
			}

			if isComplete {
				if dial.framer.hasPartialLine {
					throw ConnectionError.socket(error: NSError(domain: NSPOSIXErrorDomain, code: Int(EPROTO)))
				}
				events.yield(.closedReadStream)

				return
			}
		}
	}

	/** Hands `lines` to the application and waits until it has handled them.

	 The end-to-end flow control: nothing more is read until the application
	 has handled these lines and said so, so a server that outpaces it fills
	 the TCP window instead of a queue between the processes. Ending the
	 connection cancels this task, which ends the wait too. The wait never
	 occupies the host's command or writer task. */
	func deliver(_ lines: [Data]) async throws {
		let (acknowledgement, acknowledged) = AsyncStream<Void>.makeStream()
		events.yield(.received(lines, acknowledged: acknowledged))
		for await _ in acknowledgement {}
		try Task.checkCancellation()
	}

	/** Cuts `data` into lines and returns the ones it completes, in order.

	 A line too long to buffer closes the connection, and nothing after it on
	 this read is framed. The lines before it are still the server's, and they
	 go out ahead of the disconnect. */
	private func readIn(_ data: Data) -> [Data] {
		guard isOpen else { return [] }

		do {
			return try dial.framer.lines(appending: data)
		} catch {
			fail(with: .other(message: String(localized: .ConnectionErrors.peerLineTooLong)))

			return error.completedLines
		}
	}

	/** Sends one queued write, returning once the transport has taken it or the
	 connection has ended. The application is told about `data` as it queued
	 it, terminator and all, whatever framing carries it.

	 The host sends one at a time and only while it is connected, so a write
	 that finds the connection closing has nowhere left to go. */
	func write(_ data: Data) async {
		guard phase == .connected, let connection = dial.connection else { return }

		events.yield(.willSend(data))

		/* RFC 6455 §5.5.1: nothing follows this side's close frame. A line
		 queued behind it is dropped, and reported sent like any other. */
		let payload = dial.webSocket.map {
			$0.lines.frames(fromQueued: data, afterClose: dial.webSocketCloseSent)
		} ?? data

		do {
			if payload.isEmpty == false {
				try await connection.send(payload)
			}
		} catch {
			/* A write the host's close cancelled, or one that failed because the
			 connection was already closing, ends quietly: the close is under
			 way and carries its own reason. Translating first would turn a
			 cancellation into a socket error. */
			guard isReasonForDisconnect(error) else { return }

			fail(with: ConnectionError.translating(error))

			return
		}

		guard phase == .connected else { return }

		events.yield(.didSend)
	}
}
