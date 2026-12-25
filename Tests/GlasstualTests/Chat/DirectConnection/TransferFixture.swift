// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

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
