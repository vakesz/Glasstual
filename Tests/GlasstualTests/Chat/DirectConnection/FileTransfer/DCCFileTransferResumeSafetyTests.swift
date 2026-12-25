// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreServices
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// An incoming transfer used to read the size of whatever already sat at the
/// offered name and offer to resume from there, before the collision-avoiding
/// rename had run. A peer offering `photo.jpg` could therefore append its data
/// on to an unrelated `photo.jpg` in the download folder — and, when the sizes
/// happened to match, report the transfer complete without a byte arriving.
@Suite("DCC file transfer resume safety")
@MainActor
struct DCCFileTransferResumeSafetyTests {
	private let registry = DCCFileTransferRegistry()

	@Test("An offered name already in use is never the one written into")
	func anExistingFileIsNotResumedInto() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let existing = (directory as NSString).appendingPathComponent("photo.jpg")
		#expect(FileManager.default.createFile(atPath: existing, contents: Data(repeating: 0xAB, count: 512)))

		let transfer = try receiver(filename: "photo.jpg", in: directory)
		await transfer.claimDestinationFile()

		let file = try #require(transfer.ownedFile)
		#expect(file.path != existing)
		/* Nothing to resume from, so the session offers no RESUME at all. */
		#expect(try await file.size() == 0)
		let untouched = try #require(FileManager.default.contents(atPath: existing))
		#expect(untouched.count == 512)
	}

	@Test("A destination is claimed once, so a partial download can carry on")
	func aClaimedDestinationIsKept() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "photo.jpg", in: directory)

		await transfer.claimDestinationFile()
		let file = try #require(transfer.ownedFile)
		try await file.write(Data(count: 128), at: 0)

		await transfer.claimDestinationFile()

		#expect(transfer.ownedFile === file)
		#expect(try await file.size() == 128)
		#expect(transfer.wireFilename == "photo.jpg")
	}

	// MARK: - A new offer of a file there is a part of

	/// The arguments of an offer that are compared with the partial's.
	struct Offer: Sendable {
		var nickname = "Alice"
		var filename = "photo.jpg"
		var filesize: UInt64 = 2048
		var security = DCCOfferSecurity.plain
		var account: String?
		var hostmask: String? = "Alice!alice@home.example"
	}

	private func add(_ offer: Offer, on session: ServerSession, port: UInt16) throws -> DCCFileTransfer {
		try #require(registry.addReceiver(
			for: session, nickname: offer.nickname, endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: port),
			filename: offer.filename, filesize: offer.filesize, token: nil, security: offer.security,
			origin: .offer, identity: DCCPeerIdentity(account: offer.account, hostmask: offer.hostmask)
		))
	}

	/// A listed download that failed with 128 bytes of the default offer.
	private func addPartial(on session: ServerSession, in directory: String) async throws -> DCCFileTransfer {
		let transfer = try add(Offer(), on: session, port: 1234)
		transfer.path = directory
		await transfer.claimDestinationFile()
		try await #require(transfer.ownedFile).write(Data(count: 128), at: 0)
		transfer.processedFilesize = 128
		transfer.enter(.failed(.transport(.closedByPeer), retry: .resume))
		return transfer
	}

	@Test("Offering the same file again goes on from the partial, on the new port")
	func newOfferAdoptsPartial() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let session = TestServerSession()
		session.markAsLoggedIn()
		let partial = try await addPartial(on: session, in: directory)
		_ = try add(Offer(filename: "other.jpg"), on: session, port: 1235)

		let offered = try add(Offer(nickname: "alice"), on: session, port: 4321)

		#expect(offered === partial)
		#expect(registry.transfers.map(\.wireFilename) == ["photo.jpg", "other.jpg"])
		#expect(partial.phase == .stopped)
		partial.open()
		await partial.negotiation.filePreparationTask?.value
		#expect(partial.phase == .negotiating(.awaitingResumeAccept))
		#expect(session.sentLines.compactMap { $0 as? String }
			== ["PRIVMSG Alice :\u{1}DCC RESUME photo.jpg 4321 128\u{1}"])
		partial.prepareForPermanentDestruction()
	}

	@Test("An offer that differs from the partial is a download of its own", arguments: [
		Offer(nickname: "mallory"), Offer(filename: "photo2.jpg"), Offer(filesize: 2049), Offer(security: .secure),
		Offer(hostmask: "Alice!alice@elsewhere.example"), Offer(hostmask: nil),
	])
	func differentOfferIsNew(offer: Offer) async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let session = TestServerSession()
		let partial = try await addPartial(on: session, in: directory)

		#expect(try add(offer, on: session, port: 4321) !== partial)
		#expect(try add(Offer(), on: TestServerSession(), port: 4321) !== partial)
		#expect(partial.peerEndpoint?.port == 1234)
		partial.prepareForPermanentDestruction()
	}

	@Test("Two offers come from one person by their account, or by user@host where either has none", arguments: [
		(DCCPeerIdentity(account: "alice", hostmask: "a!u@one"), DCCPeerIdentity(account: "Alice", hostmask: "a!u@two"), true),
		(DCCPeerIdentity(account: "alice", hostmask: "a!u@one"), DCCPeerIdentity(account: "mallory", hostmask: "a!u@one"), false),
		(DCCPeerIdentity(account: "alice", hostmask: "a!u@one"), DCCPeerIdentity(account: nil, hostmask: "b!u@ONE"), true),
		(DCCPeerIdentity(account: "alice", hostmask: "a!u@one"), DCCPeerIdentity(account: nil, hostmask: "a!u@two"), false),
		(DCCPeerIdentity(account: "*", hostmask: "a!u@one"), DCCPeerIdentity(account: "*", hostmask: "a!u@two"), false),
		(DCCPeerIdentity.unknown, DCCPeerIdentity.unknown, false),
	])
	func samePerson(first: DCCPeerIdentity, second: DCCPeerIdentity, expected: Bool) {
		#expect(first.isSamePerson(as: second, caseMapping: .rfc1459) == expected)
		#expect(second.isSamePerson(as: first, caseMapping: .rfc1459) == expected)
	}

	@Test("A partial that was moved away is not looked for: the file starts over")
	func movedPartialStartsOver() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let session = TestServerSession()
		session.markAsLoggedIn()
		let transfer = try await addPartial(on: session, in: directory)
		let moved = try #require(transfer.ownedFile)
		try FileManager.default.moveItem(atPath: moved.path, toPath: moved.path + "-elsewhere")

		transfer.open()
		await transfer.negotiation.filePreparationTask?.value

		#expect(transfer.phase == .negotiating(.connecting))
		#expect(transfer.ownedFile !== moved)
		#expect(transfer.processedFilesize == 0)
		#expect(FileManager.default.contents(atPath: moved.path + "-elsewhere")?.count == 128)
		transfer.prepareForPermanentDestruction()
	}

	@Test("A reserved destination is quarantined before any byte arrives")
	func aReservedDestinationIsQuarantined() async throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "tool.dmg", in: directory)

		await transfer.claimDestinationFile()

		let file = try #require(transfer.ownedFile)
		#expect(try await file.size() == 0)
		let url = URL(fileURLWithPath: file.path)
		let stored = try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
		#expect(stored?[kLSQuarantineAgentNameKey as String] as? String == "Glasstual")
	}

	@Test("A resume accept nobody asked for moves nothing")
	func anUnsolicitedResumeAcceptIsIgnored() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "photo.jpg", in: directory)

		transfer.didReceiveResumeAccept(512)

		#expect(transfer.processedFilesize == 0)
		#expect(transfer.phase == .stopped)
	}

	/** A `DCC ACCEPT` that arrives during the wait leaves the transfer connecting
	 rather than waiting. The wait fails only the run it was started for, and
	 only while that run is still waiting. */
	@Test("A RESUME timeout that fires after the accept arrived closes nothing")
	func aResumeTimeoutAfterTheAcceptIsIgnored() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "photo.jpg", in: directory)
		/* Where `didReceiveResumeAccept` leaves the transfer: the wait is over
		 and the connection it asked for is being made. */
		transfer.enter(.negotiating(.connecting))

		#expect(transfer.resumeTimeoutExpired(for: transfer.negotiation.runID) == false)
		#expect(transfer.phase == .negotiating(.connecting))
	}

	@Test("A RESUME timeout belonging to an earlier run closes nothing")
	func aResumeTimeoutFromAnEarlierRunIsIgnored() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "photo.jpg", in: directory)
		transfer.enter(.negotiating(.awaitingResumeAccept))

		#expect(transfer.resumeTimeoutExpired(for: UUID()) == false)
		#expect(transfer.phase == .negotiating(.awaitingResumeAccept))
	}

	@Test("A RESUME the peer never answered fails its own run, and the next one starts over")
	func anUnansweredResumeTimesOut() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(atPath: directory) }
		let transfer = try receiver(filename: "photo.jpg", in: directory)
		transfer.enter(.negotiating(.awaitingResumeAccept))

		#expect(transfer.resumeTimeoutExpired(for: transfer.negotiation.runID))
		#expect(transfer.phase == .failed(.resumeNotAnswered, retry: .restart))
	}

	private func receiver(filename: String, in directory: String) throws -> DCCFileTransfer {
		let transfer = try #require(DCCFileTransfer.receiver(
			for: TestServerSession(),
			registry: registry,
			nickname: "alice",
			endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: filename,
			filesize: 2048,
			token: nil
		))
		transfer.path = directory

		return transfer
	}

	private func temporaryDirectory() throws -> String {
		let url = URL(fileURLWithPath: NSTemporaryDirectory())
			.appendingPathComponent("GlasstualTransfers-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

		return url.path
	}
}
