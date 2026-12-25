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
}
