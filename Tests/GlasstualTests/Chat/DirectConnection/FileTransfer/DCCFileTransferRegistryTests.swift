@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Which transfer a DCC `SEND`, `RESUME` or `ACCEPT` from a peer is about.
/// Anyone on any connected network can send one, so a request has to agree with
/// the transfer about more than its port.
@Suite("DCC file transfer registry")
@MainActor
struct DCCFileTransferRegistryTests {
	private let registry = DCCFileTransferRegistry()

	private func session() -> TestServerSession {
		TestServerSession()
	}

	private func file(
		_ filename: String = "photo.jpg", of nickname: String = "alice", on session: ServerSession
	) -> DCCOfferKey {
		DCCOfferKey(peer: DCCTransferPeer(nickname: nickname, on: session), filename: filename)
	}

	private func request(
		from nickname: String = "alice", on session: ServerSession, filename: String = "photo.jpg",
		port: UInt16, token: String? = nil
	) -> DCCResumeRequest {
		DCCResumeRequest(file: file(filename, of: nickname, on: session), port: port, token: token)
	}

	private func receiver(
		on session: ServerSession,
		filename: String = "photo.jpg",
		token: String? = nil
	) throws -> DCCFileTransfer {
		try #require(registry.addReceiver(
			for: session,
			nickname: "alice",
			endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: filename,
			filesize: 1024,
			token: token,
			security: .plain,
			origin: .offer
		))
	}

	/// A listed receiver that has asked to resume from 512.
	private func resumingReceiver(
		on session: ServerSession, filename: String = "photo.jpg", token: String? = nil
	) throws -> DCCFileTransfer {
		let transfer = try receiver(on: session, filename: filename, token: token)
		transfer.processedFilesize = 512
		transfer.enter(.negotiating(.awaitingResumeAccept))
		return transfer
	}

	/// A listed sender whose offer the peer has not answered yet.
	private func offeringSender(
		on session: ServerSession, to nickname: String = "alice", token: String? = nil
	) -> DCCFileTransfer {
		let transfer = DCCFileTransfer(
			session: session, registry: registry, role: token == nil ? .sendListening : .sendReverse,
			peerNickname: nickname, filename: "photo.jpg", totalFilesize: 1024
		)
		transfer.offerToken = token
		transfer.advertisedPort = token == nil ? 1234 : nil
		transfer.enter(.negotiating(.waitingForPeer))
		registry.add(transfer)
		return transfer
	}

	private func isAnswered(token: String = "42", file: DCCOfferKey, filesize: UInt64 = 1024) -> Bool {
		registry.acceptSentOffer(
			token: token, file: file, filesize: filesize, security: .plain,
			endpoint: DCCPeerEndpoint(address: "203.0.113.9", port: 5000)
		)
	}

	// MARK: - Answers to a reverse offer

	/** A `SEND` answering a reverse offer of ours has to agree with the offer it
	 answers. One that names a different file or size is answering something else,
	 and acting on it would dial a peer for a file neither side agreed on. */
	@Test("A reverse offer is only accepted by a SEND that agrees about the file")
	func aReverseOfferIsAcceptedOnAgreement() {
		let session = session()
		let offer = offeringSender(on: session, token: "42")
		let named = file(on: session)
		let other = file("other.jpg", on: session)

		#expect(registry.sentOfferExists(token: "42", file: named))
		#expect(registry.sentOfferExists(token: "43", file: named) == false)
		#expect(registry.sentOfferExists(token: "42", file: other) == false)

		#expect(isAnswered(file: named, filesize: 999) == false)
		#expect(isAnswered(file: other) == false)
		#expect(offer.phase == .negotiating(.waitingForPeer))

		#expect(isAnswered(file: named))
		#expect(offer.peerEndpoint == DCCPeerEndpoint(address: "203.0.113.9", port: 5000))
		#expect(offer.phase == .negotiating(.connecting))
		offer.prepareForPermanentDestruction()
	}

	@Test("A SEND from another person or network, or with another token, answers no offer")
	func strangersDoNotAnswerAnOffer() {
		let session = session()
		let offer = offeringSender(on: session, token: "42")
		let strangers = [file(of: "mallory", on: session), file(on: self.session())]

		for stranger in strangers {
			#expect(registry.sentOfferExists(token: "42", file: stranger) == false)
			#expect(isAnswered(file: stranger) == false)
		}
		#expect(isAnswered(token: "43", file: file(on: session)) == false)
		#expect(offer.phase == .negotiating(.waitingForPeer))
		#expect(offer.peerEndpoint == nil)
	}

	@Test("A SEND answers an offer only while it waits for the peer", arguments: [
		FileTransferPhase.stopped, .negotiating(.preparing), .negotiating(.connecting),
		.awaitingCertificate(during: .waitingForPeer), .transferring,
		.failed(.transport(.stalled), retry: .resume), .complete(.acknowledged),
	])
	func anOfferIsAnsweredOnlyWhileWaiting(phase: FileTransferPhase) {
		let session = session()
		let offer = offeringSender(on: session, token: "42")
		offer.enter(phase)

		#expect(isAnswered(file: file(on: session)) == false)
		#expect(offer.phase == phase)
		#expect(offer.peerEndpoint == nil)
		offer.enter(.stopped)
	}

	/// The token of an offer the peer made is known to the peer, and names a
	/// download of ours rather than an offer.
	@Test("A SEND does not answer a download that carries its token")
	func aDownloadIsNotAnOffer() throws {
		let session = session()
		let download = try receiver(on: session, token: "42")
		download.enter(.negotiating(.waitingForPeer))

		#expect(registry.sentOfferExists(token: "42", file: file(on: session)) == false)
		#expect(isAnswered(file: file(on: session)) == false)
		#expect(download.phase == .negotiating(.waitingForPeer))
	}

	// MARK: - RESUME and ACCEPT

	/** A `RESUME` or `ACCEPT` names the transfer either by the port it negotiated
	 or by a reverse transfer's token. One that names both, or neither, is not a
	 request about any transfer of ours — the connection prints it as invalid
	 rather than searching on whichever half it recognises. */
	@Test("A request naming both a port and a token, or neither, is about no transfer")
	func aRequestMustNameExactlyOneOfPortAndToken() throws {
		let session = session()
		let receivers = try [resumingReceiver(on: session), resumingReceiver(on: session, token: "42")]
		let senders = [offeringSender(on: session), offeringSender(on: session, token: "42")]

		for (port, token) in [(UInt16(1234), "42" as String?), (0, nil)] {
			let request = request(on: session, port: port, token: token)
			#expect(registry.resumeAccepted(at: 512, by: request) == false)
			#expect(registry.resumeRequested(at: 512, by: request) == false)
		}
		#expect(receivers.allSatisfy { $0.phase == .negotiating(.awaitingResumeAccept) })
		#expect(senders.allSatisfy { $0.negotiation.negotiationTask == nil })
	}

	/// The answer only means anything to the transfer that asked the question:
	/// an `ACCEPT` for one that is not waiting moves an offset nothing claimed.
	@Test("An ACCEPT is acted on only while the transfer it names is waiting for one")
	func anAcceptIsActedOnOnlyWhileWaiting() throws {
		let session = session()
		let transfer = try receiver(on: session)
		transfer.processedFilesize = 512
		let accept = request(on: session, port: 1234)

		for phase in [FileTransferPhase.stopped, .negotiating(.preparing), .negotiating(.connecting), .transferring] {
			transfer.enter(phase)
			#expect(registry.resumeAccepted(at: 512, by: accept) == false)
			#expect(transfer.phase == phase)
		}

		transfer.enter(.negotiating(.awaitingResumeAccept))

		#expect(registry.resumeAccepted(at: 512, by: accept))
		#expect(transfer.phase != .negotiating(.awaitingResumeAccept))
		transfer.prepareForPermanentDestruction()
	}

	@Test("A RESUME is acted on only while the offer it names waits for the peer", arguments: [nil, "42"])
	func aResumeIsActedOnOnlyWhileWaiting(token: String?) {
		let session = session()
		let sender = offeringSender(on: session, token: token)
		let resume = request(on: session, port: token == nil ? 1234 : 0, token: token)

		for phase in [FileTransferPhase.stopped, .negotiating(.preparing), .negotiating(.connecting), .transferring] {
			sender.enter(phase)
			#expect(registry.resumeRequested(at: 512, by: resume) == false)
			#expect(sender.negotiation.negotiationTask == nil)
		}

		sender.enter(.negotiating(.waitingForPeer))
		#expect(registry.resumeRequested(at: 512, by: resume))
		#expect(sender.negotiation.negotiationTask != nil)
		sender.prepareForPermanentDestruction()
	}

	/// mIRC and others write `file.ext` in RESUME and ACCEPT whatever the file
	/// is called, so the port or the token decides which transfer is meant.
	@Test("A RESUME or ACCEPT finds its transfer whatever filename it writes", arguments: [nil, "42"])
	func placeholderFilenameIsUnderstood(token: String?) throws {
		let session = session()
		let port: UInt16 = token == nil ? 1234 : 0
		let receiver = try resumingReceiver(on: session, token: token)
		let sender = offeringSender(on: session, token: token)

		#expect(registry.resumeAccepted(
			at: 512, by: request(from: "ALICE", on: session, filename: "file.ext", port: port, token: token)
		))
		#expect(receiver.phase != .negotiating(.awaitingResumeAccept))
		#expect(registry.resumeRequested(
			at: 512, by: request(on: session, filename: "file.ext", port: port, token: token)
		))
		receiver.prepareForPermanentDestruction()
		sender.prepareForPermanentDestruction()
	}

	@Test("A RESUME or ACCEPT from another person, network, port or token moves nothing", arguments: [nil, "42"])
	func strangersAreIgnored(token: String?) throws {
		let session = session()
		let port: UInt16 = token == nil ? 1234 : 0
		let receiver = try resumingReceiver(on: session, token: token)
		let sender = offeringSender(on: session, token: token)
		let strangers = [
			request(from: "mallory", on: session, port: port, token: token),
			request(on: self.session(), port: port, token: token),
			request(on: session, port: token == nil ? 4321 : 0, token: token == nil ? nil : "43"),
			// The right number, given as the other kind of name.
			request(on: session, port: token == nil ? 0 : 42, token: token == nil ? "1234" : nil),
		]

		for stranger in strangers {
			#expect(registry.resumeAccepted(at: 512, by: stranger) == false)
			#expect(registry.resumeRequested(at: 512, by: stranger) == false)
		}
		#expect(receiver.phase == .negotiating(.awaitingResumeAccept))
		#expect(sender.phase == .negotiating(.waitingForPeer))
		#expect(sender.negotiation.negotiationTask == nil)
	}

	/// The two directions wait in different phases, and neither request may
	/// reach the other's transfer even when the phases are made to agree.
	@Test("A RESUME reaches no download and an ACCEPT no offer")
	func directionsAreSeparate() throws {
		let session = session()
		let request = request(on: session, port: 1234)
		let download = try receiver(on: session)
		download.enter(.negotiating(.waitingForPeer))
		#expect(registry.resumeRequested(at: 512, by: request) == false)

		let offer = offeringSender(on: session)
		offer.enter(.negotiating(.awaitingResumeAccept))
		#expect(registry.resumeAccepted(at: 512, by: request) == false)
		#expect(offer.phase == .negotiating(.awaitingResumeAccept))
	}

	@Test("Two transfers waiting on one port are told apart by the filename")
	func filenameDecidesBetweenCandidates() throws {
		let session = session()
		let first = try resumingReceiver(on: session, filename: "first.bin")
		// The name crossed the wire in its sanitised form.
		let second = try resumingReceiver(on: session, filename: "second:part.bin")

		#expect(registry.resumeAccepted(
			at: 512, by: request(on: session, filename: "file.ext", port: 1234)
		) == false)
		#expect(registry.resumeAccepted(
			at: 512, by: request(on: session, filename: "second_part.bin", port: 1234)
		))
		#expect(first.phase == .negotiating(.awaitingResumeAccept))
		#expect(second.phase != .negotiating(.awaitingResumeAccept))
		second.prepareForPermanentDestruction()
	}

	// MARK: - Who a transfer is with

	/// `{` is the lowercase of `[` under RFC 1459 and another character, so
	/// another person, under `ascii`.
	@Test("Nicknames are compared as the network the request arrived on compares them", arguments: [
		("rfc1459", true), ("ascii", false),
	])
	func nicknamesFollowTheCaseMapping(mapping: String, isSamePerson: Bool) {
		let session = session()
		session.supportInfo.processConfigurationData("CASEMAPPING=\(mapping)")
		let offer = offeringSender(on: session, to: "alice[]", token: "42")

		#expect(registry.sentOfferExists(token: "42", file: file(of: "ALICE{}", on: session)) == isSamePerson)
		#expect(registry.sentOfferExists(token: "42", file: file(of: "ALICE[]", on: session)))
		#expect(isAnswered(file: file(of: "alice{}", on: session)) == isSamePerson)
		offer.prepareForPermanentDestruction()
	}

	@Test("A token stays in use whichever network its transfer is on")
	func tokensAreUniqueAcrossNetworks() {
		_ = offeringSender(on: session(), token: "42")
		_ = offeringSender(on: session(), to: "bob", token: "43")

		#expect(registry.isTokenInUse("42"))
		#expect(registry.isTokenInUse("43"))
		#expect(registry.isTokenInUse("44") == false)
	}
}
