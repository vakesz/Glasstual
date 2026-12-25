// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
@testable import Glasstual
import Network
import Testing

/// Drives two `DCCTransfer` actors against each other over the loopback
/// interface, which is the only way to prove the transfer end to end without a
/// peer on the network.
@Suite("DCC transfer over loopback")
struct DCCTransferLoopbackTests {
	// MARK: - The transfers

	@Test("An empty file completes in either connection direction", arguments: [true, false])
	func emptyFileCompletes(senderListens: Bool) async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("empty-source")
		let destination = directory.appendingPathComponent("empty-destination")
		try Data().write(to: source)
		let sourceFile = try await DCCTransferFile.open(url: source, receiving: false)
		let destinationFile = try await DCCTransferFile.open(url: destination, receiving: true)
		let listener = DCCTransfer(config: senderListens
			? TransferFixture.listeningSender(file: sourceFile, fileSize: 0)
			: TransferFixture.listeningReceiver(file: destinationFile, fileSize: 0))
		var local: [DCCTransferEvent] = []
		var peerEvents: Task<[DCCTransferEvent], Never>?
		await listener.start()
		for await event in listener.events {
			local.append(event)
			if case let .listening(port) = event {
				let peer = DCCTransfer(config: senderListens
					? TransferFixture.diallingReceiver(port: port, file: destinationFile, fileSize: 0)
					: TransferFixture.diallingSender(port: port, file: sourceFile, fileSize: 0))
				peerEvents = TransferFixture.collectEvents(from: peer)
				await peer.start()
			}
		}
		let remote = try #require(await peerEvents?.value)
		#expect(local.last.map(TransferFixture.isFinished) == true)
		#expect(remote.last.map(TransferFixture.isFinished) == true)
		#expect(try await destinationFile.size() == 0)
		await sourceFile.close()
		await destinationFile.close()
	}

	@Test("A five megabyte file arrives byte for byte", .timeLimit(.minutes(1)))
	func fiveMegabyteFileSurvivesTheRoundTrip() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }

		let payload = TransferFixture.payload(byteCount: 5 * 1024 * 1024)
		let source = directory.appendingPathComponent("source.bin")
		let destination = directory.appendingPathComponent("destination.bin")
		try payload.write(to: source)

		let sender = try DCCTransfer(config: TransferFixture.listeningSender(
			file: TransferFixture.source(source),
			fileSize: UInt64(payload.count)
		))

		var senderEvents: [DCCTransferEvent] = []
		var receiverEvents: Task<[DCCTransferEvent], Never>?

		await sender.start()

		for await event in sender.events {
			senderEvents.append(event)

			guard case let .listening(port) = event else {
				continue
			}

			let receiver = try DCCTransfer(config: TransferFixture.diallingReceiver(
				port: port,
				file: TransferFixture.destination(destination),
				fileSize: UInt64(payload.count)
			))
			receiverEvents = TransferFixture.collectEvents(from: receiver)
			await receiver.start()
		}

		let received = try #require(await receiverEvents?.value)

		#expect(senderEvents.last.map(TransferFixture.isFinished) == true)
		#expect(received.last.map(TransferFixture.isFinished) == true)
		for events in [senderEvents, received] {
			let progress = events.compactMap { event -> UInt64? in
				if case let .progress(bytes) = event {
					bytes
				} else {
					nil
				}
			}
			#expect(progress.last == UInt64(payload.count))
			#expect(zip(progress, progress.dropFirst()).allSatisfy { pair in pair.0 < pair.1 })
			let finalProgressIndex = try #require(events.lastIndex { event in
				if case .progress = event {
					true
				} else {
					false
				}
			})
			let completionIndex = try #require(events.firstIndex { event in
				if case .finished = event {
					true
				} else {
					false
				}
			})
			#expect(finalProgressIndex < completionIndex)
		}

		let delivered = try Data(contentsOf: destination)
		#expect(delivered.count == payload.count)
		#expect(SHA256.hash(data: delivered) == SHA256.hash(data: payload))
	}

	/// The peer may never connect, and then what an earlier attempt wrote is all
	/// there is.
	@Test("Starting over keeps the old bytes until a sender is connected", .timeLimit(.minutes(1)))
	func startingOverKeepsBytesUntilConnected() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let payload = TransferFixture.payload(byteCount: 1027)
		let source = directory.appendingPathComponent("source")
		let destination = directory.appendingPathComponent("destination")
		try payload.write(to: source)
		let file = try TransferFixture.destination(destination)
		try await file.write(Data(count: 2048), at: 0)
		let config = TransferFixture.listeningReceiver(file: file, fileSize: UInt64(payload.count))

		let unanswered = DCCTransfer(config: config)
		await unanswered.start()
		var unansweredEvents = unanswered.events.makeAsyncIterator()
		guard case .listening = await unansweredEvents.next() else { Issue.record("Receiver did not listen"); return }
		await unanswered.cancel()
		#expect(try await file.size() == 2048)

		let receiver = DCCTransfer(config: config)
		await receiver.start()
		var iterator = receiver.events.makeAsyncIterator()
		guard case let .listening(port) = await iterator.next() else { Issue.record("Receiver did not listen"); return }
		let received = TransferFixture.collectEvents(from: receiver)
		let sender = try DCCTransfer(config: TransferFixture.diallingSender(
			port: port, file: TransferFixture.source(source), fileSize: UInt64(payload.count)
		))
		await sender.start()

		#expect(await received.value.last.flatMap(TransferFixture.completion) == .received(path: destination.path))
		#expect(try Data(contentsOf: destination) == payload)
		await sender.cancel()
	}

	@Test("Cancelling a transfer ends its events without a verdict", .timeLimit(.minutes(1)))
	func cancellingATransferEndsItsEventsWithoutAVerdict() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }

		let payload = TransferFixture.payload(byteCount: 5 * 1024 * 1024)
		let source = directory.appendingPathComponent("source.bin")
		let destination = directory.appendingPathComponent("destination.bin")
		try payload.write(to: source)

		/* The receiver listens so that the side under test is the one this
		 loop is driving: it has to be cancelled part-way through. */
		let receiver = try DCCTransfer(config: TransferFixture.listeningReceiver(
			file: TransferFixture.destination(destination),
			fileSize: UInt64(payload.count)
		))

		var receiverEvents: [DCCTransferEvent] = []
		var senderEvents: Task<[DCCTransferEvent], Never>?

		await receiver.start()

		for await event in receiver.events {
			receiverEvents.append(event)

			switch event {
			case let .listening(port):
				let sender = try DCCTransfer(config: TransferFixture.diallingSender(
					port: port,
					file: TransferFixture.source(source),
					fileSize: UInt64(payload.count)
				))
				senderEvents = TransferFixture.collectEvents(from: sender)
				await sender.start()
			case .progress:
				await receiver.cancel()
			default:
				break
			}
		}

		_ = await senderEvents?.value

		#expect(receiverEvents.contains { TransferFixture.isProgress($0) })
		#expect(receiverEvents.contains { TransferFixture.isFinished($0) } == false)
		#expect(receiverEvents.contains { TransferFixture.failure($0) != nil } == false)

		let delivered = try Data(contentsOf: TransferFixture.staged(destination))
		#expect(delivered.count < payload.count)
	}

	@Test("A peer that sends more than it announced is cut off at the cap", .timeLimit(.minutes(1)))
	func aPeerThatOvershootsIsCutOffAtTheCap() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }

		let payload = TransferFixture.payload(byteCount: 512 * 1024)
		let source = directory.appendingPathComponent("source.bin")
		let destination = directory.appendingPathComponent("destination.bin")
		try payload.write(to: source)

		/* The receiver was told the file is one byte shorter than the sender
		 will actually push, so the last block overshoots the announced size. */
		let announcedSize = UInt64(payload.count) - 1

		let sender = try DCCTransfer(config: TransferFixture.listeningSender(
			file: TransferFixture.source(source),
			fileSize: UInt64(payload.count)
		))

		var receiverEvents: Task<[DCCTransferEvent], Never>?

		await sender.start()

		for await event in sender.events {
			guard case let .listening(port) = event else {
				continue
			}

			let receiver = try DCCTransfer(config: TransferFixture.diallingReceiver(
				port: port,
				file: TransferFixture.destination(destination),
				fileSize: announcedSize
			))
			receiverEvents = TransferFixture.collectEvents(from: receiver)
			await receiver.start()
		}

		let received = try #require(await receiverEvents?.value)

		#expect(received.last.flatMap(TransferFixture.failure) == .oversizedTransfer)

		let delivered = try Data(contentsOf: TransferFixture.staged(destination))
		#expect(UInt64(delivered.count) == announcedSize)
	}

	// MARK: - The acknowledgement

	@Test("A source that grows sends only the offered byte count", .timeLimit(.minutes(1)))
	func growingSourceIsBounded() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("source")
		let destination = directory.appendingPathComponent("destination")
		let payload = TransferFixture.payload(byteCount: 100_003)
		try payload.write(to: source)
		let sender = try DCCTransfer(config: TransferFixture.listeningSender(
			file: TransferFixture.source(source),
			fileSize: 70001
		))
		var receiverEvents: Task<[DCCTransferEvent], Never>?
		var events: [DCCTransferEvent] = []
		await sender.start()
		for await event in sender.events {
			events.append(event)
			if case let .listening(port) = event {
				let receiver = try DCCTransfer(config: TransferFixture.diallingReceiver(
					port: port,
					file: TransferFixture.destination(destination),
					fileSize: 70001
				))
				receiverEvents = TransferFixture.collectEvents(from: receiver)
				await receiver.start()
			}
		}
		#expect(events.last.map(TransferFixture.isFinished) == true)
		#expect(await receiverEvents?.value.last.map(TransferFixture.isFinished) == true)
		#expect(try Data(contentsOf: destination) == Data(payload.prefix(70001)))
	}

	@Test("RESUME commits into an already listening sender without rebinding", .timeLimit(.minutes(1)))
	func resumeListeningSender() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let payload = TransferFixture.payload(byteCount: 100_003)
		let source = directory.appendingPathComponent("source")
		let destination = directory.appendingPathComponent("destination")
		try payload.write(to: source)
		let file = try DCCTransferFile(url: destination, receiving: true)
		try await file.write(Data(payload.prefix(37003)), at: 0)
		let sender = try DCCTransfer(config: TransferFixture.listeningSender(
			file: TransferFixture.source(source),
			fileSize: UInt64(payload.count)
		))
		var receiverEvents: Task<[DCCTransferEvent], Never>?
		var listeningCount = 0
		var events: [DCCTransferEvent] = []
		await sender.start()
		for await event in sender.events {
			events.append(event)
			if case let .listening(port) = event {
				listeningCount += 1
				#expect(await sender.commitResumeOffset(37003))
				var config = TransferFixture.diallingReceiver(
					port: port,
					file: file,
					fileSize: UInt64(payload.count)
				)
				config.resumeOffset = 37003
				let receiver = DCCTransfer(config: config)
				receiverEvents = TransferFixture.collectEvents(from: receiver)
				await receiver.start()
			}
			if case .connected = event {
				#expect(await sender.commitResumeOffset(1) == false)
			}
		}
		#expect(listeningCount == 1)
		#expect(events.last.map(TransferFixture.isFinished) == true)
		#expect(await receiverEvents?.value.last.map(TransferFixture.isFinished) == true)
		#expect(try Data(contentsOf: destination) == payload)
		await file.close()
	}

	@Test("A listener with no accepting peer expires", .timeLimit(.minutes(1)))
	func acceptanceDeadline() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("source")
		try Data([1]).write(to: source)
		var config = try TransferFixture.listeningSender(file: TransferFixture.source(source), fileSize: 1)
		config.acceptanceTimeout = .milliseconds(100)
		let sender = DCCTransfer(config: config)
		let events = TransferFixture.collectEvents(from: sender)
		await sender.start()
		#expect(await events.value.last.flatMap(TransferFixture.failure) == .connectTimeout)
	}

	@Test("A listener that expects one address takes nothing from another", .timeLimit(.minutes(1)))
	func listenerRefusesAnUnexpectedPeer() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("source")
		let destination = directory.appendingPathComponent("destination")
		try Data([1]).write(to: source)
		let sourceFile = try await DCCTransferFile.open(url: source, receiving: false)
		let destinationFile = try await DCCTransferFile.open(url: destination, receiving: true)
		var config = TransferFixture.listeningReceiver(file: destinationFile, fileSize: 1)
		// Documentation range: never the loopback address the peer dials from.
		config.expectedPeerAddress = "192.0.2.7"
		config.acceptanceTimeout = .seconds(2)
		let listener = DCCTransfer(config: config)
		var local: [DCCTransferEvent] = []
		var peerEvents: Task<[DCCTransferEvent], Never>?
		await listener.start()
		for await event in listener.events {
			local.append(event)
			if case let .listening(port) = event {
				let peer = DCCTransfer(config: TransferFixture.diallingSender(
					port: port, file: sourceFile, fileSize: 1
				))
				peerEvents = TransferFixture.collectEvents(from: peer)
				await peer.start()
			}
		}
		_ = await peerEvents?.value
		let failure = try #require(local.last.flatMap(TransferFixture.failure))
		#expect([DCCTransferError.rejectedPeerAddress, .connectTimeout].contains(failure))
		#expect(try await destinationFile.size() == 0)
		await sourceFile.close()
		await destinationFile.close()
	}

	@Test("An idle connected sender cannot hold a receiver forever, and is reported as stalled", .timeLimit(.minutes(1)))
	func receiverInactivityDeadline() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		var config = try TransferFixture.listeningReceiver(
			file: TransferFixture.destination(directory.appendingPathComponent("destination")),
			fileSize: 42
		)
		config.inactivityTimeout = .milliseconds(100)
		let receiver = DCCTransfer(config: config)
		var connection: NetworkConnection<TCP>?
		var events: [DCCTransferEvent] = []
		await receiver.start()
		for await event in receiver.events {
			events.append(event)
			if case let .listening(port) = event {
				let peer = try NetworkConnection(
					to: .hostPort(host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port))),
					using: .parameters { TCP() }
				)
				connection = peer
				try await peer.send(Data())
			}
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .stalled)
		withExtendedLifetime(connection) {}
	}

	/// Offers `byteCount` bytes and lets `peer` answer over a plain connection,
	/// which stays open until `peer` returns.
	private func send(
		_ byteCount: Int,
		closeTimeout: Duration = .seconds(30),
		to peer: @escaping @Sendable (NetworkConnection<TCP>) async throws -> Void
	) async throws -> [DCCTransferEvent] {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("source")
		try Data(repeating: 7, count: byteCount).write(to: source)
		var config = try TransferFixture.listeningSender(
			file: TransferFixture.source(source), fileSize: UInt64(byteCount)
		)
		config.closeTimeout = closeTimeout
		let sender = DCCTransfer(config: config)
		var answering: Task<Void, Error>?
		var events: [DCCTransferEvent] = []
		await sender.start()
		for await event in sender.events {
			events.append(event)
			if case let .listening(port) = event {
				let endpoint = try NWEndpoint.hostPort(
					host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port))
				)
				answering = Task {
					try await peer(NetworkConnection(to: endpoint, using: .parameters { TCP() }))
				}
			}
		}
		try await answering?.value
		return events
	}

	private nonisolated static func read(_ byteCount: Int, from connection: NetworkConnection<TCP>) async throws { // nonisolated: pure
		var count = 0
		while count < byteCount {
			count += try await connection.receive(atLeast: 1, atMost: 65536).content.count
		}
	}

	@Test("A peer that never acknowledges and closes completes, but not as acknowledged", .timeLimit(.minutes(1)))
	func acklessCompletion() async throws {
		let events = try await send(100_003) { peer in
			try await Self.read(100_003, from: peer)
			try await peer.send(Data(), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.completion) == .unacknowledged)
	}

	@Test("A truncated acknowledgement followed by the end of the stream is a failure", .timeLimit(.minutes(1)))
	func truncatedAcknowledgementFails() async throws {
		let events = try await send(1) { peer in
			try await Self.read(1, from: peer)
			try await peer.send(Data([0, 0]), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .closedByPeer)
	}

	@Test("A peer that acknowledges half the file and closes did not get it", .timeLimit(.minutes(1)))
	func halfAcknowledged() async throws {
		let events = try await send(100_002) { peer in
			try await Self.read(100_002, from: peer)
			try await peer.send(DCCTransfer.acknowledgement(for: 50001), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .closedByPeer)
	}

	@Test("A nonsense acknowledgement does not stop the send", .timeLimit(.minutes(1)))
	func nonsenseAcknowledgement() async throws {
		let size = 4 * 1024 * 1024
		let events = try await send(size) { peer in
			try await peer.send(DCCTransfer.acknowledgement(for: UInt64(size) + 1))
			try await Self.read(size, from: peer)
			try await peer.send(DCCTransfer.acknowledgement(for: UInt64(size)))
		}
		#expect(events.last.flatMap(TransferFixture.completion) == .acknowledged)
	}

	@Test("Acknowledgements that keep advancing outlast the wait for the last one", .timeLimit(.minutes(1)))
	func slowAcknowledgements() async throws {
		let events = try await send(8, closeTimeout: .seconds(1)) { peer in
			try await Self.read(8, from: peer)
			for received in UInt64(1) ... 8 {
				try await Task.sleep(for: .milliseconds(200))
				try await peer.send(DCCTransfer.acknowledgement(for: received))
			}
		}
		#expect(events.last.map(TransferFixture.isFinished) == true)
	}

	@Test("A peer that goes silent once it has been sent everything stalls the transfer", .timeLimit(.minutes(1)))
	func silentPeer() async throws {
		let events = try await send(8, closeTimeout: .milliseconds(100)) { peer in
			try await Self.read(8, from: peer)
			// Holds the connection open until the sender gives up.
			_ = try? await peer.receive(atLeast: 1, atMost: 1)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .stalled)
	}

	@Test(
		"The acknowledgement is the running total as a big-endian 32-bit count",
		arguments: [
			(UInt64(0), Data([0, 0, 0, 0])),
			(UInt64(1), Data([0, 0, 0, 1])),
			(UInt64(65536), Data([0, 1, 0, 0])),
			(UInt64(UInt32.max), Data([255, 255, 255, 255])),
			// Past 4 GiB the count wraps, as the protocol says.
			(UInt64(UInt32.max) + 2, Data([0, 0, 0, 1])),
		]
	)
	func acknowledgementCarriesTheRunningTotal(byteCount: UInt64, expected: Data) {
		#expect(DCCTransfer.acknowledgement(for: byteCount) == expected)
	}
}

/// Shared scaffolding for the loopback transfers.
enum TransferFixture {
	static let loopbackHost = "127.0.0.1"
	/// A range well clear of anything a developer machine is likely to serve.
	static let portRange: ClosedRange<UInt16> = 49250 ... 49450

	static func makeDirectory() throws -> URL {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("DCCTransferTests-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

		return directory
	}

	static func remove(_ directory: URL) {
		try? FileManager.default.removeItem(at: directory)
	}

	/// Deterministic filler: a checksum only proves anything if the bytes vary.
	static func payload(byteCount: Int) -> Data {
		var data = Data(count: byteCount)

		data.withUnsafeMutableBytes { buffer in
			for index in 0 ..< byteCount {
				buffer[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7)
			}
		}

		return data
	}

	/// Reserves the file a transfer reads from. The transfer only ever uses
	/// the descriptor it is handed, so the test opens it the same way the
	/// application does.
	static func source(_ url: URL) throws -> DCCTransferFile {
		try DCCTransferFile(url: url, receiving: false)
	}

	/// Reserves the file a transfer writes into.
	static func destination(_ url: URL) throws -> DCCTransferFile {
		try DCCTransferFile(url: url, receiving: true)
	}

	/// Where a download that has not completed keeps its bytes.
	static func staged(_ url: URL) -> URL {
		url.appendingPathExtension("part")
	}

	static func listeningSender(file: DCCTransferFile, fileSize: UInt64) -> DCCTransfer.Config {
		DCCTransfer.Config(
			role: .sender,
			endpoint: .listen(portRange: portRange),
			file: file,
			fileSize: fileSize
		)
	}

	static func listeningReceiver(file: DCCTransferFile, fileSize: UInt64) -> DCCTransfer.Config {
		DCCTransfer.Config(
			role: .receiver,
			endpoint: .listen(portRange: portRange),
			file: file,
			fileSize: fileSize
		)
	}

	static func diallingReceiver(
		port: UInt16,
		file: DCCTransferFile,
		fileSize: UInt64
	) -> DCCTransfer.Config {
		DCCTransfer.Config(
			role: .receiver,
			endpoint: .connect(host: loopbackHost, port: port, interfaceName: nil, timeout: .seconds(20)),
			file: file,
			fileSize: fileSize
		)
	}

	static func diallingSender(
		port: UInt16,
		file: DCCTransferFile,
		fileSize: UInt64
	) -> DCCTransfer.Config {
		DCCTransfer.Config(
			role: .sender,
			endpoint: .connect(host: loopbackHost, port: port, interfaceName: nil, timeout: .seconds(20)),
			file: file,
			fileSize: fileSize
		)
	}

	/// Drains the other side's events concurrently: only one consumer may read
	/// an `AsyncStream`, and the test body is busy with its own side.
	static func collectEvents(from transfer: DCCTransfer) -> Task<[DCCTransferEvent], Never> {
		let events = transfer.events

		return Task {
			var collected: [DCCTransferEvent] = []

			for await event in events {
				collected.append(event)
			}

			return collected
		}
	}

	static func isFinished(_ event: DCCTransferEvent) -> Bool {
		completion(event) != nil
	}

	static func completion(_ event: DCCTransferEvent) -> DCCTransfer.Completion? {
		guard case let .finished(completion) = event else {
			return nil
		}

		return completion
	}

	static func isProgress(_ event: DCCTransferEvent) -> Bool {
		if case .progress = event {
			return true
		}

		return false
	}

	static func failure(_ event: DCCTransferEvent) -> DCCTransferError? {
		guard case let .failed(error) = event else {
			return nil
		}

		return error
	}
}
