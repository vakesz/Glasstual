@testable import Glasstual
import Testing

/// Which listed transfer a DCC `SEND`, `RESUME` or `ACCEPT` from a peer is
/// about. Anyone on any connected network can send one, so a request has to
/// agree with the transfer about more than its port.
@Suite("File transfer scope")
@MainActor
struct FileTransferScopeTests {
	private let center = FileTransferStore()

	private func session() -> TestServerSession {
		TestServerSession()
	}

	private func receiver(
		on session: ServerSession,
		nickname: String = "alice",
		filename: String = "photo.jpg",
		token: String? = nil
	) throws -> FileTransfer {
		try #require(FileTransfer.receiver(
			for: session,
			center: center,
			nickname: nickname,
			address: "203.0.113.5",
			port: 1234,
			filename: filename,
			filesize: 1024,
			token: token
		))
	}

	/// A listed receiver that has asked to resume from 512.
	private func resumingReceiver(
		on session: ServerSession, filename: String = "photo.jpg", token: String? = nil
	) throws -> FileTransfer {
		let transfer = try receiver(on: session, filename: filename, token: token)
		transfer.processedFilesize = 512
		transfer.enter(.negotiating(.awaitingResumeAccept))
		center.model.add(transfer)
		return transfer
	}

	/// A listed sender whose offer the peer has not answered yet.
	private func offeringSender(on session: ServerSession, token: String? = nil) -> FileTransfer {
		let transfer = FileTransfer(
			session: session, center: center, role: token == nil ? .sendListening : .sendReverse,
			peerNickname: "alice", filename: "photo.jpg", totalFilesize: 1024
		)
		transfer.offerToken = token
		transfer.advertisedPort = token == nil ? 1234 : nil
		transfer.enter(.negotiating(.waitingForPeer))
		center.model.add(transfer)
		return transfer
	}

	/** A `RESUME` or `ACCEPT` names the transfer either by the port it negotiated
	 or by a reverse transfer's token. One that names both, or neither, is not a
	 request about any transfer of ours — the connection prints it as invalid
	 rather than searching on whichever half it recognises. */
	@Test("A request naming both a port and a token, or neither, is about no transfer")
	func aRequestMustNameExactlyOneOfPortAndToken() throws {
		let session = session()
		let transfer = try resumingReceiver(on: session)

		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "photo.jpg", port: 1234, token: "42"
		) == false)
		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "photo.jpg", port: 0, token: nil
		) == false)
		#expect(transfer.phase == .negotiating(.awaitingResumeAccept))
	}

	/// The answer only means anything to the transfer that asked the question:
	/// an `ACCEPT` for one that is not waiting moves an offset nothing claimed.
	@Test("An ACCEPT is acted on only while the transfer it names is waiting for one")
	func anAcceptIsActedOnOnlyWhileWaiting() throws {
		let session = session()
		let transfer = try receiver(on: session)
		transfer.processedFilesize = 512
		center.model.add(transfer)

		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "photo.jpg", port: 1234, token: nil
		) == false)
		#expect(transfer.phase == .stopped)

		transfer.enter(.negotiating(.awaitingResumeAccept))

		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "photo.jpg", port: 1234, token: nil
		))
		#expect(transfer.phase != .negotiating(.awaitingResumeAccept))
		transfer.prepareForPermanentDestruction()
	}

	/** A `SEND` answering a reverse offer of ours has to agree with the offer it
	 answers. One that names a different file or size is answering something else,
	 and acting on it would dial a peer for a file neither side agreed on. */
	@Test("A reverse offer is only accepted by a SEND that agrees about the file")
	func aReverseOfferIsAcceptedOnAgreement() {
		let session = session()
		let offer = offeringSender(on: session, token: "42")

		#expect(center.sentOfferExists(withToken: "42", on: session, peerNickname: "alice", filename: "photo.jpg"))
		#expect(center.sentOfferExists(withToken: "43", on: session, peerNickname: "alice", filename: "photo.jpg") == false)
		#expect(center.sentOfferExists(withToken: "42", on: session, peerNickname: "alice", filename: "other.jpg") == false)

		#expect(center.sentOfferAccepted(
			withToken: "42", on: session, peerNickname: "alice", filename: "photo.jpg",
			address: "203.0.113.9", port: 5000, filesize: 999
		) == false)
		#expect(offer.phase == .negotiating(.waitingForPeer))

		#expect(center.sentOfferAccepted(
			withToken: "42", on: session, peerNickname: "alice", filename: "photo.jpg",
			address: "203.0.113.9", port: 5000, filesize: 1024
		))
		#expect(offer.peerEndpoint?.address == "203.0.113.9")
		#expect(offer.peerEndpoint?.port == 5000)
		#expect(offer.phase == .negotiating(.connecting))
		offer.prepareForPermanentDestruction()
	}

	/// mIRC and others write `file.ext` in RESUME and ACCEPT whatever the file
	/// is called, so the port or the token decides which transfer is meant.
	@Test("A RESUME or ACCEPT finds its transfer whatever filename it writes", arguments: [nil, "42"])
	func placeholderFilenameIsUnderstood(token: String?) throws {
		let session = session()
		let port: UInt16 = token == nil ? 1234 : 0
		let receiver = try resumingReceiver(on: session, token: token)
		let sender = offeringSender(on: session, token: token)

		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "ALICE", filename: "file.ext", port: port, token: token
		))
		#expect(receiver.phase != .negotiating(.awaitingResumeAccept))
		#expect(center.resumeRequested(
			at: 512, on: session, peerNickname: "alice", filename: "file.ext", port: port, token: token
		))
		receiver.prepareForPermanentDestruction()
		sender.prepareForPermanentDestruction()
	}

	@Test("An ACCEPT from another person, network, port or token moves nothing", arguments: [nil, "42"])
	func strangersAreIgnored(token: String?) throws {
		let session = session()
		let port: UInt16 = token == nil ? 1234 : 0
		let transfer = try resumingReceiver(on: session, token: token)
		let isAccepted = { (session: ServerSession, nickname: String, port: UInt16, token: String?) in
			center.resumeAccepted(
				at: 512, on: session, peerNickname: nickname, filename: "photo.jpg", port: port, token: token
			)
		}

		#expect(isAccepted(session, "mallory", port, token) == false)
		#expect(isAccepted(TestServerSession(), "alice", port, token) == false)
		#expect(isAccepted(session, "alice", token == nil ? 4321 : 0, token == nil ? nil : "43") == false)
		#expect(transfer.phase == .negotiating(.awaitingResumeAccept))
	}

	@Test("Two transfers waiting on one port are told apart by the filename")
	func filenameDecidesBetweenCandidates() throws {
		let session = session()
		let first = try resumingReceiver(on: session, filename: "first.bin")
		// The name crossed the wire in its sanitised form.
		let second = try resumingReceiver(on: session, filename: "second:part.bin")

		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "file.ext", port: 1234, token: nil
		) == false)
		#expect(center.resumeAccepted(
			at: 512, on: session, peerNickname: "alice", filename: "second_part.bin", port: 1234, token: nil
		))
		#expect(first.phase == .negotiating(.awaitingResumeAccept))
		#expect(second.phase != .negotiating(.awaitingResumeAccept))
		second.prepareForPermanentDestruction()
	}
}
