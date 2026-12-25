// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What the server's frames amount to, in the order they arrived.
public nonisolated enum WebSocketFrameEvent: Sendable, Equatable {
	/// A complete message, reassembled from its fragments.
	case message(Data, WebSocketFrameKind)
	case ping(Data)
	case pong
	/// The server began the closing handshake. `code` is nil when the frame
	/// carried no status.
	case close(code: UInt16?, reason: Data)
}

/** The server broke the framing. The events completed before the fault are
 still the server's, and the caller hands them on before failing the
 connection, the same stance ``LineFramingError`` takes. */
public nonisolated struct WebSocketFrameError: Error, Sendable {
	public nonisolated enum Kind: Error, Sendable, Equatable {
		/// A message grew past the ceiling.
		case messageTooBig
		/// A text message that is not UTF-8, which RFC 6455 §8.1 fails with 1007.
		case invalidPayloadData
		/// Anything else RFC 6455 says a client must fail the connection for.
		case protocolViolation
	}

	public let kind: Kind
	public let completedEvents: [WebSocketFrameEvent]
}

/** Reads the server's side of an RFC 6455 connection out of a byte stream.

 Frames are found by offset and the consumed bytes are dropped once per read,
 so a read carrying thousands of short messages costs one pass. A message is
 limited to `maximumMessageSize` bytes across all of its fragments, and that
 is checked from the frame header, before its payload is buffered.

 Servers never mask, and a masked frame is a protocol error, as are reserved
 bits, unknown opcodes, a fragmented or oversized control frame, and a
 continuation that continues nothing. No extension is ever negotiated, so no
 reserved bit has a meaning. A close frame must carry a code a peer may send
 and a UTF-8 reason, and a text message must be UTF-8. */
public nonisolated struct WebSocketFrameDecoder: Sendable {
	private let maximumMessageSize: Int
	private var pending = Data()
	private var fragments: (kind: WebSocketFrameKind, payload: Data)?

	public init(maximumMessageSize: Int) {
		precondition(maximumMessageSize >= 0)
		self.maximumMessageSize = maximumMessageSize
	}

	/// Whether part of a frame, or part of a fragmented message, is waiting
	/// for bytes that have not arrived.
	public var hasPartialFrame: Bool {
		pending.isEmpty == false || fragments != nil
	}

	/// The events `data` completes, in order.
	public mutating func events(appending data: Data) throws(WebSocketFrameError) -> [WebSocketFrameEvent] {
		pending.append(data)

		var events: [WebSocketFrameEvent] = []
		var offset = pending.startIndex

		do {
			while let frame = try frame(at: offset) {
				offset = frame.end

				if let event = try assemble(frame) {
					events.append(event)
				}
			}
		} catch {
			throw WebSocketFrameError(kind: error, completedEvents: events)
		}

		pending.removeSubrange(pending.startIndex ..< offset)

		return events
	}

	private nonisolated struct Frame {
		let isFinal: Bool
		let opcode: WebSocketOpcode
		let payload: Data
		let end: Data.Index
	}

	/// The frame starting at `offset`, or nil when it has not all arrived.
	private func frame(at offset: Data.Index) throws(WebSocketFrameError.Kind) -> Frame? {
		let available = pending.endIndex - offset

		guard available >= 2 else { return nil }

		let first = pending[offset]
		let second = pending[offset + 1]

		guard first & 0x70 == 0, second & 0x80 == 0, let opcode = WebSocketOpcode(rawValue: first & 0x0F) else {
			throw .protocolViolation
		}

		let isFinal = first & 0x80 != 0
		var headerLength = 2
		var length = UInt64(second & 0x7F)

		if length == 126 {
			guard available >= 4 else { return nil }

			length = UInt64(pending[offset + 2]) << 8 | UInt64(pending[offset + 3])
			headerLength = 4
		} else if length == 127 {
			guard available >= 10 else { return nil }

			length = (2 ..< 10).reduce(0) { $0 << 8 | UInt64(pending[offset + $1]) }
			headerLength = 10
		}

		if opcode.isControl {
			guard isFinal, length <= 125 else { throw .protocolViolation }
		} else {
			let buffered = opcode == .continuation ? fragments?.payload.count ?? 0 : 0

			guard length <= UInt64(maximumMessageSize - buffered) else { throw .messageTooBig }
		}

		let payloadLength = Int(length)

		guard available >= headerLength + payloadLength else { return nil }

		let payloadStart = offset + headerLength
		let end = payloadStart + payloadLength

		return Frame(isFinal: isFinal, opcode: opcode, payload: Data(pending[payloadStart ..< end]), end: end)
	}

	/// What `frame` adds up to, once its message is whole.
	private mutating func assemble(_ frame: Frame) throws(WebSocketFrameError.Kind) -> WebSocketFrameEvent? {
		switch frame.opcode {
		case .continuation:
			guard fragments != nil else { throw .protocolViolation }

			/* Appended where it is held: a copy taken out first shares the
			 buffer, and the append then copies everything gathered so far,
			 once per fragment. */
			fragments?.payload.append(frame.payload)

			guard frame.isFinal, let message = fragments.take() else { return nil }

			return try Self.complete(message.payload, kind: message.kind)
		case .text, .binary:
			guard fragments == nil else { throw .protocolViolation }

			let kind: WebSocketFrameKind = frame.opcode == .text ? .text : .binary

			guard frame.isFinal else {
				fragments = (kind, frame.payload)

				return nil
			}

			return try Self.complete(frame.payload, kind: kind)
		case .close:
			return try Self.close(from: frame.payload)
		case .ping:
			return .ping(frame.payload)
		case .pong:
			return .pong
		}
	}

	/// A whole message, once a text one is known to be UTF-8.
	private static func complete(_ payload: Data, kind: WebSocketFrameKind) throws(WebSocketFrameError.Kind) -> WebSocketFrameEvent {
		guard kind == .binary || String(validating: payload, as: UTF8.self) != nil else { throw .invalidPayloadData }

		return .message(payload, kind)
	}

	private static func close(from payload: Data) throws(WebSocketFrameError.Kind) -> WebSocketFrameEvent {
		guard payload.isEmpty == false else {
			return .close(code: nil, reason: Data())
		}

		guard payload.count >= 2 else { throw .protocolViolation }

		let start = payload.startIndex
		let code = UInt16(payload[start]) << 8 | UInt16(payload[start + 1])
		let reason = Data(payload[(start + 2)...])

		guard WebSocketCloseCode.isValidOnTheWire(code), String(validating: reason, as: UTF8.self) != nil else {
			throw .protocolViolation
		}

		return .close(code: code, reason: reason)
	}
}
