// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Which secret, if any, an upload carries, and how a file is named to the host.
@MainActor
@Suite("File upload request")
struct FileUploadRequestTests {
	private func authorization(_ session: TestServerSession) throws -> String? {
		let address = try #require(FileHostAddress("https://files.example.org/uploads"))
		return FileUploadRequest(address: address, fileName: "a.txt", contentType: "text/plain")
			.urlRequest(credential: FileUploadCredential(session: session, address: address))
			.value(forHTTPHeaderField: "Authorization")
	}

	// MARK: - Credentials

	@Test("A session signed in with PLAIN sends the same name and password")
	func plain() throws {
		let session = FileUploadFixture.session()
		try FileUploadFixture.signIn(session, with: "PLAIN")

		#expect(try authorization(session) == "Basic " + Data("me:secret".utf8).base64EncodedString())
	}

	@Test("A session signed in with OAUTHBEARER sends the same token")
	func bearer() async throws {
		let session = FileUploadFixture.session()
		session.config.pendingSASLBearerToken = .set("token.abc-123==")
		try await FileUploadFixture.secure(session)
		defer { session.stopAllTimers() }
		try FileUploadFixture.signIn(session, with: "OAUTHBEARER")

		#expect(try authorization(session) == "Bearer token.abc-123==")
	}

	@Test("What is sent is what the server was given, whatever the settings hold by now")
	func editedSettings() throws {
		let session = FileUploadFixture.session()
		try FileUploadFixture.signIn(session, with: "PLAIN")
		session.config.username = "someone"
		session.config.pendingNicknamePassword = .set("another secret")

		#expect(try authorization(session) == "Basic " + Data("me:secret".utf8).base64EncodedString())
	}

	@Test("A server nobody checked does not choose who else gets the secret", arguments: [
		("files.example.org", false), ("irc.example.org", true),
	])
	func unverifiedServer(host: String, sendsCredential: Bool) async throws {
		let session = FileUploadFixture.session()
		try await FileUploadFixture.secure(session, assurance: .unverified)
		defer { session.stopAllTimers() }
		session.credentialConsent = CredentialConsent(
			host: "irc.example.org", port: 6697, certificateFingerprint: session.socket?.peerCertificateFingerprint
		)
		try FileUploadFixture.signIn(session, with: "PLAIN")
		let address = try #require(FileHostAddress("https://\(host)/uploads"))

		#expect((FileUploadCredential(session: session, address: address) != nil) == sendsCredential)
		session.supportInfo.processConfigurationData("soju.im/FILEHOST=https://\(host)/uploads")
		let destination = try #require(FileUploadDestination(session: session))
		#expect(destination.chatSecurity == .unverified)
		#expect((destination.account != nil) == sendsCredential)
	}

	@Test("A session still proving it knows the password sends nothing", arguments: ["SCRAM-SHA-256", "SCRAM-SHA-512"])
	func scram(mechanism: String) throws {
		let session = FileUploadFixture.session()
		try FileUploadFixture.exchange(session, with: mechanism)
		try #require(session.sasl.exchange?.mechanism.wireName == mechanism)

		#expect(try authorization(session) == nil)
	}

	@Test("A session with a password that is not signed in sends nothing")
	func notSignedIn() throws {
		let session = FileUploadFixture.session()

		#expect(try authorization(session) == nil)
	}

	@Test("A server password is never sent")
	func serverPassword() throws {
		let session = FileUploadFixture.session(password: nil)
		var server = ServerEndpoint()
		server.pendingServerPassword = .set("server secret")
		session.config.serverList = [server]

		#expect(try authorization(session) == nil)
	}

	@Test("907 proves no exchange, so nothing is sent")
	func signedInByTheServer() throws {
		let session = FileUploadFixture.session(isLoggedIn: false)
		try FileUploadFixture.exchange(session, with: "PLAIN")
		try FileUploadFixture.receive("907 me :You have already authenticated using SASL", on: session)
		session.markAsLoggedIn()
		try #require(session.isCapabilityEnabled(.isIdentifiedWithSASL))

		#expect(try authorization(session) == nil)
	}

	@Test("A session that signed out sends nothing")
	func signedOut() throws {
		let session = FileUploadFixture.session()
		try FileUploadFixture.signIn(session, with: "PLAIN")
		session.sasl.loggedOut()

		#expect(try authorization(session) == nil)
	}

	@Test("A session whose credentials are withheld sends nothing")
	func withheld() throws {
		let session = FileUploadFixture.session()
		try FileUploadFixture.signIn(session, with: "PLAIN")
		session.sessionCredentials.withholdsAccountCredentials = true

		#expect(try authorization(session) == nil)
	}

	@Test("Success from a server whose certificate nobody checked is not consent")
	func unverifiedCertificate() async throws {
		let session = FileUploadFixture.session()
		try await FileUploadFixture.secure(session, assurance: .unverified)
		defer { session.stopAllTimers() }
		// The server says 903 without ever asking for the password.
		try FileUploadFixture.exchange(session, with: "PLAIN")
		session.sasl.receiveResult(.saslsuccess)

		#expect(try authorization(session) == nil)
	}

	@Test("A credential a header cannot hold is not sent", arguments: [
		FileUploadCredential.password(username: "a:b", password: "c"),
		.password(username: "", password: "c"),
		.password(username: "a\r\nX: y", password: "c"),
		.password(username: "a", password: "c\nd"),
		.bearerToken(""),
		.bearerToken("=="),
		.bearerToken("a b"),
		.bearerToken("a\r\nX: y"),
		.bearerToken("a=b"),
	])
	func unusableCredential(credential: FileUploadCredential) throws {
		let address = try #require(FileHostAddress("https://files.example.org/uploads"))
		let request = FileUploadRequest(address: address, fileName: "a", contentType: "text/plain")
			.urlRequest(credential: credential)

		#expect(request.value(forHTTPHeaderField: "Authorization") == nil)
	}

	// MARK: - The rest of the request

	@Test("The request names the file and nothing else about it")
	func headers() throws {
		let address = try #require(FileHostAddress("https://files.example.org/uploads"))
		let request = FileUploadRequest(address: address, fileName: "/Users/me/Secret/photo.png", contentType: "image/png")
			.urlRequest(credential: nil)

		#expect(request.httpMethod == "POST")
		#expect(request.url == address.url)
		#expect(request.httpShouldHandleCookies == false)
		#expect(request.allHTTPHeaderFields == [
			"Content-Type": "image/png",
			"Content-Disposition": "attachment; filename=\"photo.png\"",
		])
	}

	@Test("A file name cannot leave its quotes or its line", arguments: [
		("photo.png", "attachment; filename=\"photo.png\""),
		("my photo.png", "attachment; filename=\"my photo.png\""),
		("a\"b.txt", "attachment; filename=\"a_b.txt\"; filename*=UTF-8''a%22b.txt"),
		("a\\b.txt", "attachment; filename=\"a_b.txt\"; filename*=UTF-8''a%5Cb.txt"),
		("50%.txt", "attachment; filename=\"50_.txt\"; filename*=UTF-8''50%25.txt"),
		("a\r\nX-Evil: 1.txt", "attachment; filename=\"a__X-Evil: 1.txt\""),
		("kép.png", "attachment; filename=\"k_p.png\"; filename*=UTF-8''k%C3%A9p.png"),
		("ke\u{301}p.png", "attachment; filename=\"k_p.png\"; filename*=UTF-8''k%C3%A9p.png"),
		("写真.png", "attachment; filename=\"__.png\"; filename*=UTF-8''%E5%86%99%E7%9C%9F.png"),
		("", "attachment; filename=\"file\""),
		("..", "attachment; filename=\"file\""),
		("/", "attachment; filename=\"file\""),
	])
	func contentDisposition(name: String, header: String) {
		#expect(FileUploadRequest.contentDisposition(fileName: name) == header)
	}
}
