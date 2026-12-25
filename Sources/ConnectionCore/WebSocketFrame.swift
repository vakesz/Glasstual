// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The frame opcodes RFC 6455 defines. Every other value is a protocol error.
public nonisolated enum WebSocketOpcode: UInt8, Sendable {
	case continuation = 0x0
	case text = 0x1
	case binary = 0x2
	case close = 0x8
	case ping = 0x9
	case pong = 0xA

	var isControl: Bool {
		rawValue & 0x8 != 0
	}
}

/// The close status codes the host sends or tells apart.
public nonisolated enum WebSocketCloseCode {
	public static let normalClosure: UInt16 = 1000
	public static let goingAway: UInt16 = 1001
	public static let protocolError: UInt16 = 1002
	public static let invalidFramePayloadData: UInt16 = 1007
	public static let messageTooBig: UInt16 = 1009

	/** Whether a peer may send `code` in a close frame.

	 RFC 6455 §7.4 reserves 1004, forbids 1005, 1006 and 1015 on the wire, and
	 leaves the rest below 3000 to the IANA registry, whose assignments stop at
	 1014. 3000 through 4999 are for libraries and applications. */
	static func isValidOnTheWire(_ code: UInt16) -> Bool {
		switch code {
		case 1000 ... 1003, 1007 ... 1014, 3000 ... 4999: true
		default: false
		}
	}

	/// A control frame carries at most 125 bytes, two of them the code.
	public static let maximumReasonLength = 123
}

/// Which data opcode a message arrived in, or is to be sent in.
public nonisolated enum WebSocketFrameKind: Sendable, Equatable {
	case text
	case binary
}
