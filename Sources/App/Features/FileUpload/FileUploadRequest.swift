// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The request that sends one file, as `soju.im/FILEHOST` describes it.

 `URLSession` adds `Content-Length` from the file it streams. Nothing about the
 file but its name and type goes along, and nothing about the reader but the
 credential. */
nonisolated struct FileUploadRequest: Sendable {
	let address: FileHostAddress
	let fileName: String
	let contentType: String

	func urlRequest(credential: FileUploadCredential?) -> URLRequest {
		var request = URLRequest(url: address.url)
		request.httpMethod = "POST"
		request.httpShouldHandleCookies = false
		request.setValue(contentType, forHTTPHeaderField: "Content-Type")
		request.setValue(Self.contentDisposition(fileName: fileName), forHTTPHeaderField: "Content-Disposition")
		// The server asks for no sign-in before it refuses, so it goes along.
		if let authorization = credential?.headerValue {
			request.setValue(authorization, forHTTPHeaderField: "Authorization")
		}
		return request
	}

	/// The name a file is uploaded under: its last path component, composed,
	/// on one line.
	static func name(of path: String) -> String {
		let component = path.split(separator: "/").last.map(String.init) ?? ""
		var name = ""
		for scalar in component.precomposedStringWithCanonicalMapping.unicodeScalars {
			switch scalar.properties.generalCategory {
			case .control, .lineSeparator, .paragraphSeparator: name.append("_")
			default: name.unicodeScalars.append(scalar)
			}
		}
		return name.isEmpty || name == "." || name == ".." ? "file" : name
	}

	/** `Content-Disposition` naming the file (RFC 6266).

	 The quoted form holds plain characters only. A name with any other gets the
	 encoded form too, which a server reads in preference to the first. */
	static func contentDisposition(fileName: String) -> String {
		let name = name(of: fileName)
		let plain = String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
			isPlain(scalar) ? scalar : "_"
		}))
		let quoted = "attachment; filename=\"\(plain)\""
		guard plain != name else { return quoted }
		return quoted + "; filename*=UTF-8''" + encoded(name)
	}

	/// Printable ASCII that means nothing inside a quoted string. A percent
	/// sign is left out because some servers decode it there.
	private static func isPlain(_ scalar: Unicode.Scalar) -> Bool {
		(0x20 ... 0x7E).contains(scalar.value) && "\"\\%".unicodeScalars.contains(scalar) == false
	}

	/// `value-chars` of RFC 8187: every other byte of the UTF-8 is escaped.
	private static func encoded(_ name: String) -> String {
		name.utf8.reduce(into: "") { result, byte in
			switch byte {
			case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
			     UInt8(ascii: "0") ... UInt8(ascii: "9"),
			     UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
				result.append(Character(Unicode.Scalar(byte)))
			default:
				result.append("%")
				let digits = String(byte, radix: 16, uppercase: true)
				result.append(digits.count == 1 ? "0" + digits : digits)
			}
		}
	}
}
