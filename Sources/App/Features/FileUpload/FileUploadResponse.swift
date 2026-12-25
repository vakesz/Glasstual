// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What a file host's answer means. Only its status and headers are read.
nonisolated enum FileUploadResponse {
	/// The link to the uploaded file, which only `201` with a usable address
	/// gives. A relative address continues from the one uploaded to.
	static func link(
		in response: HTTPURLResponse, from address: FileHostAddress, signedIn: Bool
	) throws(FileUploadError) -> URL {
		switch response.statusCode {
		case 201: break
		case 300 ..< 400: throw .redirected
		case 401: throw signedIn ? .signInRefused : .signInRequired
		case 403: throw .forbidden
		case 413: throw .tooLargeForServer(limit: maximumSize(in: response.value(forHTTPHeaderField: "Upload-Limit")))
		case 415: throw .typeRefused
		case 400 ..< 500: throw .rejected(status: response.statusCode)
		case 500...: throw .serverFailed(status: response.statusCode)
		default: throw .noUsableLink
		}

		guard let location = response.value(forHTTPHeaderField: "Location"),
		      location.utf8.count <= FileHostAddress.maximumLength,
		      let link = FileHostAddress.webAddress(location, relativeTo: address.url),
		      link.absoluteString.utf8.count <= FileHostAddress.maximumLength
		else { throw .noUsableLink }
		return link
	}

	/// The `maxsize` an `Upload-Limit` header gives, in bytes.
	static func maximumSize(in header: String?) -> Int64? {
		guard let header, header.utf8.count <= 1024 else { return nil }
		for parameter in header.split(whereSeparator: { $0 == "," || $0 == ";" }) {
			let halves = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
			guard halves.count == 2, halves[0].lowercased() == "maxsize" else { continue }
			guard halves[1].utf8.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }),
			      let size = Int64(halves[1]), size > 0
			else { return nil }
			return size
		}
		return nil
	}
}
