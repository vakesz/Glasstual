// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Writes client frames, which RFC 6455 requires to be masked.
public nonisolated enum WebSocketFrameEncoder {
	/// One unfragmented frame. `maskingKey` comes from a strong random source
	/// at the call site, a fresh one per frame.
	public static func frame(_ opcode: WebSocketOpcode, payload: Data, maskingKey: UInt32) -> Data {
		var frame = Data(capacity: payload.count + 14)
		frame.append(0x80 | opcode.rawValue)

		switch payload.count {
		case 0 ..< 126:
			frame.append(0x80 | UInt8(payload.count))
		case 126 ... Int(UInt16.max):
			frame.append(0x80 | 126)
			frame.append(contentsOf: withUnsafeBytes(of: UInt16(payload.count).bigEndian, Array.init))
		default:
			frame.append(0x80 | 127)
			frame.append(contentsOf: withUnsafeBytes(of: UInt64(payload.count).bigEndian, Array.init))
		}

		let key = withUnsafeBytes(of: maskingKey.bigEndian, Array.init)
		frame.append(contentsOf: key)
		frame.append(contentsOf: payload.enumerated().map { index, byte in byte ^ key[index & 3] })

		return frame
	}

	/// A close frame with `code`, or with no status at all when it is nil.
	public static func close(code: UInt16?, maskingKey: UInt32) -> Data {
		let payload = code.map { Data(withUnsafeBytes(of: $0.bigEndian, Array.init)) } ?? Data()

		return frame(.close, payload: payload, maskingKey: maskingKey)
	}
}
