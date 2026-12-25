// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Only `201` with an address that can be put in a message is a success.
@MainActor
@Suite("File upload response")
struct FileUploadResponseTests {
	private func link(
		_ status: Int, _ headers: [String: String] = [:], signedIn: Bool = false
	) throws -> String {
		let address = try #require(FileHostAddress("https://files.example.org/net/uploads"))
		let response = try #require(HTTPURLResponse(
			url: address.url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
		))
		return try FileUploadResponse.link(in: response, from: address, signedIn: signedIn).absoluteString
	}

	@Test("A link may be relative and may lead to another host", arguments: [
		("https://files.example.org/net/uploads/abc.png", "https://files.example.org/net/uploads/abc.png"),
		("https://cdn.example.net/abc", "https://cdn.example.net/abc"),
		("/net/uploads/abc.png", "https://files.example.org/net/uploads/abc.png"),
		("uploads/abc.png", "https://files.example.org/net/uploads/abc.png"),
		("//cdn.example.net/abc", "https://cdn.example.net/abc"),
	])
	func usableLinks(location: String, expected: String) throws {
		#expect(try link(201, ["Location": location]) == expected)
	}

	@Test("A link that is not a plain web address is refused", arguments: [
		"",
		"http://files.example.org/abc",
		"javascript:alert(1)",
		"https://user@files.example.org/abc",
		"https://user:secret@files.example.org/abc",
		"//user@files.example.org/abc",
		"https://files.example.org/a b",
		"https:///abc",
		"https://files.example.org/" + String(repeating: "a", count: 2048),
	])
	func unusableLinks(location: String) {
		#expect(throws: FileUploadError.noUsableLink) { try link(201, ["Location": location]) }
	}

	@Test("A relative link is held to the limit after it is completed")
	func overlongRelativeLink() {
		let location = "/" + String(repeating: "a", count: 2040)
		#expect(throws: FileUploadError.noUsableLink) { try link(201, ["Location": location]) }
	}

	@Test("Success without a link is a failure", arguments: [200, 201, 202, 204])
	func missingLink(status: Int) {
		#expect(throws: FileUploadError.noUsableLink) { try link(status) }
	}

	@Test("A status other than 201 is no success, whatever link comes with it", arguments: [
		(200, FileUploadError.noUsableLink),
		(302, .redirected),
		(307, .redirected),
		(400, .rejected(status: 400)),
		(403, .forbidden),
		(415, .typeRefused),
		(429, .rejected(status: 429)),
		(500, .serverFailed(status: 500)),
		(503, .serverFailed(status: 503)),
	])
	func failures(status: Int, error: FileUploadError) {
		#expect(throws: error) { try link(status, ["Location": "https://files.example.org/abc"]) }
	}

	@Test("401 says whether a sign-in is missing or was refused")
	func unauthorized() {
		#expect(throws: FileUploadError.signInRequired) { try link(401) }
		#expect(throws: FileUploadError.signInRefused) { try link(401, signedIn: true) }
	}

	@Test("413 carries the server's limit when it gives a plausible one", arguments: [
		("maxsize=52428800", 52_428_800),
		("foo=1, MaxSize = 10", 10),
		("foo=1; maxsize=10", 10),
		("maxsize=", nil),
		("maxsize=0", nil),
		("maxsize=-1", nil),
		("maxsize=+1", nil),
		("maxsize=1e9", nil),
		("maxsize=99999999999999999999999", nil),
		("size=10", nil),
	] as [(String, Int64?)])
	func tooLarge(header: String, limit: Int64?) {
		#expect(throws: FileUploadError.tooLargeForServer(limit: limit)) {
			try link(413, ["Upload-Limit": header])
		}
	}
}
