// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The subprotocols the IRCv3 WebSocket specification defines.
nonisolated enum WebSocketSubprotocol: String, Codable, Sendable, CaseIterable {
	/// Text frames: every line is UTF-8.
	case text = "text.ircv3.net"
	/// Binary frames: lines are bytes in whatever encoding the session uses.
	case binary = "binary.ircv3.net"
}

/// Where a WebSocket upgrade is requested, and which subprotocols it offers.
nonisolated struct WebSocketTransportOptions: Codable, Sendable, Equatable {
	/// The longest request target accepted, in UTF-8 bytes.
	static let maximumPathLength = 1024

	/// The request target: percent-encoded, starting with `/`, with an optional
	/// query and no fragment.
	var path = "/"
	/// The offer, most preferred first.
	var subprotocols = WebSocketSubprotocol.allCases

	/** Whether `path` can be written into a request line as it is.

	 It starts with `/`, holds only printable ASCII with no space and no `#`,
	 every `%` begins a two-digit escape, and URL parsing gives back exactly
	 the same path and query. A CR, LF or NUL can therefore never reach the
	 request, which is what keeps a configured path from splitting it. */
	static func isValidPath(_ path: String) -> Bool {
		let bytes = Array(path.utf8)

		guard bytes.first == UInt8(ascii: "/"), bytes.count <= maximumPathLength else {
			return false
		}

		var index = 0
		while index < bytes.count {
			let byte = bytes[index]

			guard byte > 0x20, byte < 0x7F, byte != UInt8(ascii: "#") else {
				return false
			}

			guard byte == UInt8(ascii: "%") else {
				index += 1

				continue
			}

			guard index + 2 < bytes.count, isHexDigit(bytes[index + 1]), isHexDigit(bytes[index + 2]) else {
				return false
			}

			index += 3
		}

		guard let components = URLComponents(string: "ws://host" + path) else {
			return false
		}

		return components.percentEncodedPath + (components.percentEncodedQuery.map { "?" + $0 } ?? "") == path
	}

	private static func isHexDigit(_ byte: UInt8) -> Bool {
		switch byte {
		case UInt8(ascii: "0") ... UInt8(ascii: "9"),
		     UInt8(ascii: "a") ... UInt8(ascii: "f"),
		     UInt8(ascii: "A") ... UInt8(ascii: "F"):
			true
		default:
			false
		}
	}
}
