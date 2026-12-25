// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation
@testable import Glasstual
import Testing

@Suite("DCC owned files")
struct DCCTransferFileTests {
	@Test("Simultaneous offers reserve distinct files, including dangling symlinks")
	func exclusiveReservations() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent("file.bin")
		let staged = directory.appendingPathComponent("file.bin.part")
		try FileManager.default.createSymbolicLink(
			at: staged,
			withDestinationURL: directory.appendingPathComponent("absent")
		)
		let files = try await withThrowingTaskGroup(of: DCCTransferFile.self) { group in
			for _ in 0 ..< 12 {
				group.addTask { try DCCTransferFile(url: url, receiving: true) }
			}
			var files: [DCCTransferFile] = []
			for try await file in group {
				files.append(file)
			}
			return files
		}
		#expect(Set(files.map(\.path)).count == 12)
		#expect(files.allSatisfy { $0.path != staged.path && $0.path.hasSuffix(".part") })
		#expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("absent").path))
		for file in files {
			await file.close()
		}
	}

	@Test("Replacing the destination path cannot redirect writes or authorize resume")
	func replacedDestination() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let moved = directory.appendingPathComponent("partial.bin")
		let file = try DCCTransferFile(url: directory.appendingPathComponent("file.bin"), receiving: true)
		let url = URL(fileURLWithPath: file.path)
		try await file.write(Data([1, 2]), at: 0)
		try FileManager.default.moveItem(at: url, to: moved)
		try Data([9, 9, 9]).write(to: url)
		try await file.write(Data([3]), at: 2)
		await #expect(throws: DCCTransferError.fileUnwritable) { try await file.size() }
		await #expect(throws: DCCTransferError.fileUnwritable) { try await file.truncate() }
		await #expect(throws: DCCTransferError.fileUnwritable) { try await file.finish() }
		await file.close()
		#expect(try Data(contentsOf: moved) == Data([1, 2, 3]))
		#expect(try Data(contentsOf: url) == Data([9, 9, 9]))
	}

	@Test("Source identity is pinned before its pathname is replaced")
	func pinnedSource() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent("file.bin")
		try Data([1, 2, 3]).write(to: url)
		let file = try DCCTransferFile(url: url, receiving: false)
		try FileManager.default.removeItem(at: url)
		try Data([9, 9, 9]).write(to: url)
		#expect(try await file.read(at: 0, count: 3) == Data([1, 2, 3]))
		await file.close()
	}

	@Test("Closing preserves both partials and empty reservations")
	func closePreservesFiles() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent("file.bin")
		let first = try DCCTransferFile(url: url, receiving: true)
		let second = try DCCTransferFile(url: url, receiving: true)
		try await first.write(Data([1, 2, 3]), at: 0)
		await first.close()
		await second.close()
		#expect(try Data(contentsOf: URL(fileURLWithPath: first.path)) == Data([1, 2, 3]))
		#expect(try Data(contentsOf: URL(fileURLWithPath: second.path)).isEmpty)
	}

	@Test("A FIFO source is rejected without blocking the offer", .timeLimit(.minutes(1)))
	func nonregularSource() throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent("pipe")
		#expect(mkfifo(url.path, S_IRUSR | S_IWUSR) == 0)
		#expect(throws: DCCTransferError.fileUnreadable) { try DCCTransferFile(url: url, receiving: false) }
	}

	@Test("A name that fills NAME_MAX is trimmed where something is added to it")
	func longNames() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent(String(repeating: "a", count: 251) + ".bin")
		let first = try DCCTransferFile(url: url, receiving: true)
		let second = try DCCTransferFile(url: url, receiving: true)
		#expect(URL(fileURLWithPath: first.path).lastPathComponent == String(repeating: "a", count: 246) + ".bin.part")
		#expect(URL(fileURLWithPath: second.path).lastPathComponent == String(repeating: "a", count: 244) + "_1.bin.part")
		#expect(try await first.finish() == url.path)
		let suffixed = try await second.finish()
		#expect(URL(fileURLWithPath: suffixed).lastPathComponent == String(repeating: "a", count: 249) + "_1.bin")
		await first.close()
		await second.close()
	}

	@Test("A complete download takes the next free name and replaces nothing")
	func finishingNeverReplaces() async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let url = directory.appendingPathComponent("file.bin")
		let file = try DCCTransferFile(url: url, receiving: true)
		#expect(file.path == url.path + ".part")
		try await file.write(Data([1, 2, 3]), at: 0)
		try Data([9]).write(to: url)
		try Data([8]).write(to: directory.appendingPathComponent("file_1.bin"))

		let finished = try await file.finish()

		#expect(URL(fileURLWithPath: finished).lastPathComponent == "file_2.bin")
		#expect(try Data(contentsOf: URL(fileURLWithPath: finished)) == Data([1, 2, 3]))
		#expect(try Data(contentsOf: url) == Data([9]))
		#expect(FileManager.default.fileExists(atPath: file.path) == false)
		#expect(try await file.finish() == finished)
		#expect(try await file.size() == 3)
		await file.close()
	}

	@Test("Timeout cancels the operation before returning to its owner", .timeLimit(.minutes(1)))
	func writeDeadlineCancelsOperation() async {
		let (events, continuation) = AsyncStream<Bool>.makeStream()
		await #expect(throws: DCCTransferError.stalled) {
			try await DCCTransport.withTimeout(.milliseconds(50), failingWith: .stalled) {
				defer { continuation.yield(Task.isCancelled); continuation.finish() }
				try await Task.sleep(for: .seconds(60))
			}
		}
		var iterator = events.makeAsyncIterator()
		#expect(await iterator.next() == true)
	}
}
