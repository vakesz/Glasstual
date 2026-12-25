// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Nothing is sent that the reader did not confirm, to a host they did not see,
/// and what comes back goes to the conversation it was started in.
@MainActor
@Suite("File uploads", .timeLimit(.minutes(1)))
struct FileUploadsTests {
	private struct AddedLink {
		let link: String
		let conversation: String
		let replaced: String?
	}

	/// The uploads of one signed-in session, with what they asked for.
	@MainActor
	private final class Fixture {
		let session = FileUploadFixture.session()
		let channel: Conversation
		let other: Conversation
		let host: URL
		let folder = FileManager.default.temporaryDirectory
			.appendingPathComponent("FileUploadsTests-\(UUID().uuidString)", isDirectory: true)
		private(set) var links: [AddedLink] = []
		private(set) var questions: [UUID] = []
		private(set) var closedQuestions: [UUID] = []
		private(set) var uploads: FileUploads!

		init(answers: FileUploadTestProtocol.Answer..., signedIn: Bool = true) throws {
			host = FileUploadTestProtocol.register(answers)
			channel = try #require(session.findConversationOrCreate("#channel"))
			other = try #require(session.findConversationOrCreate("#other"))
			if signedIn {
				try FileUploadFixture.signIn(session, with: "PLAIN")
			}
			advertise(host)
			let conversations = [channel, other]
			uploads = FileUploads(
				staging: FileUploadStaging(folder: folder),
				transfer: FileUploadTransfer(protocolClasses: [FileUploadTestProtocol.self]),
				dependencies: FileUploadDependencies(
					conversation: { identifier in conversations.first { $0.uniqueIdentifier == identifier } },
					ask: { [weak self] in self?.questions.append($0.id) },
					closeQuestion: { [weak self] in self?.closedQuestions.append($0) },
					addLink: { [weak self] in self?.links.append(AddedLink(link: $0.absoluteString, conversation: $1, replaced: $2)) }
				)
			)
		}

		func advertise(_ url: URL?) {
			session.supportInfo.processConfigurationData(
				url.map { "soju.im/FILEHOST=\($0.absoluteString)" } ?? "-soju.im/FILEHOST"
			)
		}

		/// Starts an upload of `texts` and waits until the reader is asked.
		func start(_ texts: String..., in conversation: Conversation? = nil, replacing text: String? = nil) async throws -> UUID {
			let asked = questions.count
			let id = try #require(uploads.start(
				texts.map(FileUploadSource.text), in: conversation ?? channel, replacing: text
			))
			try await Eventually.until("the question") { questions.count > asked }
			return id
		}

		func phase(_ id: UUID) -> FileUploads.Phase? {
			uploads.uploads.first { $0.id == id }?.phase
		}

		var copies: [String] {
			(try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
		}

		isolated deinit {
			_ = uploads.finishForTermination()
			try? FileManager.default.removeItem(at: folder)
		}
	}

	// MARK: - Never to an unseen host

	@Test("A redirect is refused, and neither the file nor the sign-in follows it")
	func redirect() async throws {
		let target = FileUploadTestProtocol.register([.link("/stolen")])
		let fixture = try Fixture(answers: .init(redirect: target))
		let id = try await fixture.start("text")

		fixture.uploads.confirm(id)
		try await Eventually.until("the refusal") { fixture.phase(id) == .failed(.redirected) }

		#expect(FileUploadTestProtocol.requests(to: fixture.host).count == 1)
		#expect(FileUploadTestProtocol.requests(to: target).isEmpty)
		#expect(fixture.links.isEmpty)
	}

	@Test("An address that changed while the question was open is not used")
	func changedAddress() async throws {
		let other = FileUploadTestProtocol.register([.link("/other")])
		let fixture = try Fixture(answers: .link("/first"))
		let id = try await fixture.start("text")

		fixture.advertise(other)
		fixture.uploads.confirm(id)

		#expect(fixture.phase(id) == .failed(.destinationChanged))
		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
		#expect(FileUploadTestProtocol.requests(to: other).isEmpty)

		// Trying again asks again, about the new address.
		fixture.uploads.retry(id)
		#expect(fixture.phase(id) == .confirming)
		#expect(fixture.questions == [id, id])
		#expect(fixture.uploads.uploads.first?.destination?.address.url == other)
		fixture.uploads.confirm(id)
		try await Eventually.until("the link") { fixture.links.count == 1 }
		#expect(FileUploadTestProtocol.requests(to: other).count == 1)
	}

	@Test("An address that changed between two files stops the second")
	func changedAddressBetweenFiles() async throws {
		let fixture = try Fixture(answers: .link("/1"), .link("/2"))
		let first = try await fixture.start("first")
		let second = try await fixture.start("second", in: fixture.other)
		fixture.uploads.confirm(first)
		fixture.uploads.confirm(second)

		fixture.advertise(nil)
		try await Eventually.until("both to stop") {
			fixture.phase(first) == .failed(.unavailable) && fixture.phase(second) == .failed(.unavailable)
		}

		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
	}

	@Test("Signing out while the question is open is a change too")
	func changedAccount() async throws {
		let fixture = try Fixture(answers: .link("/first"))
		let id = try await fixture.start("text")
		#expect(fixture.uploads.uploads.first?.destination?.account == .password(name: "me"))

		fixture.session.sasl.loggedOut()
		fixture.uploads.confirm(id)

		#expect(fixture.phase(id) == .failed(.destinationChanged))
		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
	}

	// MARK: - What is sent, and where the link goes

	@Test("Nothing is sent before the reader agrees, and the link goes to its conversation")
	func confirmedUpload() async throws {
		let fixture = try Fixture(answers: .link("/uploads/abc.txt"))
		let id = try await fixture.start("text", in: fixture.other, replacing: "text")

		#expect(fixture.phase(id) == .confirming)
		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
		#expect(fixture.copies.count == 1)

		fixture.uploads.confirm(id)
		try await Eventually.until("the link") { fixture.links.isEmpty == false }

		let host = try #require(fixture.host.host())
		#expect(fixture.links.map(\.link) == ["https://\(host)/uploads/abc.txt"])
		#expect(fixture.links.map(\.conversation) == [fixture.other.uniqueIdentifier])
		#expect(fixture.links.map(\.replaced) == ["text"])
		#expect(fixture.uploads.uploads.isEmpty)
		let request = try #require(FileUploadTestProtocol.requests(to: fixture.host).first)
		#expect(request.httpMethod == "POST")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("me:secret".utf8).base64EncodedString())
		#expect(request.value(forHTTPHeaderField: "Content-Type") == "text/plain; charset=utf-8")
		#expect(request.value(forHTTPHeaderField: "Cookie") == nil)
		#expect(request.value(forHTTPHeaderField: "Referer") == nil)
		try await Eventually.until("the copy to go") { fixture.copies.isEmpty }
	}

	@Test("A session that is not signed in uploads without a sign-in")
	func anonymousUpload() async throws {
		let fixture = try Fixture(answers: .init(status: 401), signedIn: false)
		let id = try await fixture.start("text")
		#expect(fixture.uploads.uploads.first?.destination?.account == nil)

		fixture.uploads.confirm(id)
		try await Eventually.until("the refusal") { fixture.phase(id) == .failed(.signInRequired) }

		let request = try #require(FileUploadTestProtocol.requests(to: fixture.host).first)
		#expect(request.value(forHTTPHeaderField: "Authorization") == nil)
	}

	@Test("Files are sent one at a time, in order")
	func order() async throws {
		let fixture = try Fixture(answers: .link("/1"), .link("/2"), .link("/3"))
		let first = try await fixture.start("one", "two")
		let second = try await fixture.start("three", in: fixture.other)

		fixture.uploads.confirm(first)
		fixture.uploads.confirm(second)
		#expect(fixture.phase(second) == .waiting)
		try await Eventually.until("three links") { fixture.links.count == 3 }

		#expect(fixture.links.map { URL(string: $0.link)?.path() } == ["/1", "/2", "/3"])
		#expect(fixture.links.map(\.conversation) == [
			fixture.channel.uniqueIdentifier, fixture.channel.uniqueIdentifier, fixture.other.uniqueIdentifier,
		])
	}

	// MARK: - Stopping and trying again

	@Test("Trying again continues with the file that failed")
	func retry() async throws {
		let fixture = try Fixture(answers: .link("/1"), .init(status: 503), .link("/2"))
		let id = try await fixture.start("one", "two")
		fixture.uploads.confirm(id)
		try await Eventually.until("the failure") { fixture.phase(id) == .failed(.serverFailed(status: 503)) }
		#expect(fixture.links.count == 1)
		#expect(fixture.copies.count == 1)

		fixture.uploads.retry(id)
		try await Eventually.until("the second link") { fixture.links.count == 2 }

		#expect(FileUploadTestProtocol.requests(to: fixture.host).count == 3)
		#expect(fixture.questions == [id])
		#expect(fixture.uploads.uploads.isEmpty)
	}

	@Test("Cancelling stops the transfer, and the next one starts")
	func cancel() async throws {
		let fixture = try Fixture(answers: .init(holds: true), .link("/2"))
		let first = try await fixture.start("one")
		let second = try await fixture.start("two", in: fixture.other)
		fixture.uploads.confirm(first)
		fixture.uploads.confirm(second)
		try await Eventually.until("the first request") {
			FileUploadTestProtocol.requests(to: fixture.host).count == 1
		}

		fixture.uploads.cancel(first)
		try await Eventually.until("the second link") { fixture.links.count == 1 }

		#expect(fixture.links.map(\.conversation) == [fixture.other.uniqueIdentifier])
		#expect(FileUploadTestProtocol.stopCount(fixture.host) >= 1)
		#expect(fixture.uploads.uploads.isEmpty)
		try await Eventually.until("the copies to go") { fixture.copies.isEmpty }
	}

	@Test("Declining sends nothing and removes the copy")
	func decline() async throws {
		let fixture = try Fixture(answers: .link("/1"))
		let id = try await fixture.start("one")

		fixture.uploads.cancel(id)

		#expect(fixture.uploads.uploads.isEmpty)
		#expect(fixture.closedQuestions == [id])
		try await Eventually.until("the copy to go") { fixture.copies.isEmpty }
		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
	}

	@Test("Quitting leaves no copy behind")
	func quitting() async throws {
		let fixture = try Fixture()
		_ = try await fixture.start("one")
		_ = try await fixture.start("two")
		try #require(fixture.copies.count == 2)

		await fixture.uploads.finishForTermination().value

		#expect(fixture.uploads.uploads.isEmpty)
		#expect(fixture.copies.isEmpty)
	}

	@Test("Closing a conversation cancels its uploads only")
	func closedConversation() async throws {
		let fixture = try Fixture(answers: .link("/1"))
		_ = try await fixture.start("one")
		let kept = try await fixture.start("two", in: fixture.other)

		fixture.uploads.chatSession(
			fixture.session.fixture.chatSession, didRemoveConversation: fixture.channel, on: fixture.session
		)

		#expect(fixture.uploads.uploads.map(\.id) == [kept])
	}

	// MARK: - Failures

	@Test("A transport failure says what went wrong", arguments: [
		(URLError.Code.notConnectedToInternet, FileUploadError.unreachable),
		(.cannotFindHost, .unreachable),
		(.timedOut, .timedOut),
		(.networkConnectionLost, .interrupted),
		(.serverCertificateUntrusted, .untrustedCertificate),
		(.secureConnectionFailed, .untrustedCertificate),
	])
	func transportFailure(code: URLError.Code, error: FileUploadError) async throws {
		let fixture = try Fixture(answers: .init(failure: code))
		let id = try await fixture.start("one")

		fixture.uploads.confirm(id)

		try await Eventually.until("the failure") { fixture.phase(id) == .failed(error) }
	}

	@Test("A proxy with no address is never gone around")
	func unavailableProxy() async throws {
		let fixture = try Fixture(answers: .link("/1"))
		fixture.session.config.proxyType = .socks5
		fixture.session.config.proxyAddress = nil
		let id = try await fixture.start("one")

		fixture.uploads.confirm(id)
		try await Eventually.until("the failure") { fixture.phase(id) == .failed(.proxyUnavailable) }

		#expect(FileUploadTestProtocol.requests(to: fixture.host).isEmpty)
	}

	@Test("Nothing starts where nothing can be uploaded")
	func unavailable() throws {
		let fixture = try Fixture(answers: .link("/1"))
		let console = try #require(fixture.session.findConversationOrCreate("raw", isConsole: true))
		let chat = try #require(fixture.session.findConversationOrCreate("peer", as: .directChat))
		#expect(fixture.uploads.start([.text("a")], in: console) == nil)
		#expect(fixture.uploads.start([.text("a")], in: chat) == nil)
		#expect(fixture.uploads.start([], in: fixture.channel) == nil)

		fixture.advertise(nil)
		#expect(fixture.uploads.start([.text("a")], in: fixture.channel) == nil)
		#expect(fixture.uploads.uploads.isEmpty)
	}

	@Test("Files that cannot be copied fail before the question, and cannot be tried again")
	func failedPreparation() async throws {
		let fixture = try Fixture(answers: .link("/1"))
		let id = try #require(fixture.uploads.start([.file(URL(fileURLWithPath: "/usr"))], in: fixture.channel))
		try await Eventually.until("the failure") { fixture.phase(id) == .failed(.notAFile) }

		fixture.uploads.retry(id)

		#expect(fixture.phase(id) == .failed(.notAFile))
		#expect(fixture.questions.isEmpty)
		fixture.uploads.cancel(id)
		#expect(fixture.uploads.uploads.isEmpty)
	}
}
