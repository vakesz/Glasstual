// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

actor RecordingFileLogSink {
	private(set) var operations: [FileLogOperation] = []
	private let blocksFirstWrite: Bool
	private let firstWriteResult: FileLogResult
	private var writeCount = 0
	private var blockedWrite: CheckedContinuation<Void, Never>?
	private var waitingForWrite: CheckedContinuation<Void, Never>?

	init(blocksFirstWrite: Bool = false, firstWriteResult: FileLogResult = FileLogResult()) {
		self.blocksFirstWrite = blocksFirstWrite
		self.firstWriteResult = firstWriteResult
	}

	func process(_ operation: FileLogOperation) async -> FileLogResult {
		operations.append(operation)
		if case .write = operation {
			writeCount += 1
			if writeCount == 1 {
				if blocksFirstWrite {
					await withCheckedContinuation { continuation in
						blockedWrite = continuation
						waitingForWrite?.resume()
						waitingForWrite = nil
					}
				}
				return firstWriteResult
			}
		}
		return FileLogResult()
	}

	func waitUntilWriteBlocks() async {
		if blockedWrite != nil {
			return
		}
		await withCheckedContinuation { waitingForWrite = $0 }
	}

	func releaseWrite() {
		blockedWrite?.resume()
		blockedWrite = nil
	}
}

@MainActor
@Suite("Transcript log commands", .timeLimit(.minutes(1)))
struct FileLogCommandsTests {
	@Test("A blocked write leaves MainActor responsive and cannot be overtaken by flush or shutdown")
	func blockedWriteKeepsOrder() async {
		let sink = RecordingFileLogSink(blocksFirstWrite: true)
		let commands = FileLogCommands(sink: FileLogSinkPort { await sink.process($0) })
		let destination = FileLogDestination(
			folder: .directory(URL(fileURLWithPath: "/unused")),
			relativePath: "Console"
		)
		let identifier = UUID()
		let date = Date()
		let first = FileLogOperation.write(identifier, destination, date, "begin")
		commands.submit(first)
		await sink.waitUntilWriteBlocks()
		await expectMainActor()

		let remaining: [FileLogOperation] = [
			.write(identifier, destination, date, "body"),
			.reopen(identifier, destination, date.addingTimeInterval(86400)),
			.write(identifier, destination, date.addingTimeInterval(86400), "end"),
			.close(identifier),
			.sweep(date),
			.flush,
		]
		for operation in remaining {
			#expect(commands.submit(operation))
		}
		let (finished, completion) = AsyncStream<Bool>.makeStream()
		commands.finish { completion.yield($0); completion.finish() }
		#expect(!commands.submit(.write(identifier, destination, date, "too late")))
		#expect(await sink.operations == [first])
		await sink.releaseWrite()
		for await succeeded in finished {
			#expect(succeeded)
		}
		#expect(await sink.operations == [first] + remaining + [.shutdown])
	}

	@Test("A failed write is reported by flush and drain without dropping later accepted commands")
	func failuresReachBarriers() async {
		let sink = RecordingFileLogSink(firstWriteResult: FileLogResult(failure: .outOfSpace))
		var reports: [FileLogFailure] = []
		let commands = FileLogCommands(sink: FileLogSinkPort { await sink.process($0) }, reportFailure: { reports.append($0) })
		let destination = FileLogDestination(
			folder: .directory(URL(fileURLWithPath: "/unused")),
			relativePath: "Console"
		)
		let identifier = UUID()
		commands.submit(.write(identifier, destination, Date(), "failed"))
		commands.submit(.close(identifier))
		commands.submit(.write(identifier, destination, Date(), "retry"))
		#expect(await commands.flush() == false)
		#expect(reports == [.outOfSpace])
		let drained = await withCheckedContinuation { continuation in
			commands.finish { continuation.resume(returning: $0) }
		}
		#expect(!drained)
		#expect(await sink.operations.count == 5)
	}

	@Test("An unreachable folder is reported once, and again after it was reachable")
	func folderFailureIsReportedOnce() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let blocked = directory.appendingPathComponent("folder")
		try Data().write(to: blocked)
		var reports: [FileLogFailure] = []
		let commands = FileLogCommands(reportFailure: { reports.append($0) })
		let destination = FileLogDestination(folder: .directory(blocked), relativePath: "Console")
		let (first, second) = (UUID(), UUID())

		for identifier in [first, second, first] {
			commands.submit(.write(identifier, destination, Date(), "lost"))
		}
		#expect(await commands.flush() == false)
		#expect(reports == [.folderUnavailable])

		try FileManager.default.removeItem(at: blocked)
		for identifier in [first, second] {
			commands.submit(.write(identifier, destination, Date(), "kept"))
			commands.submit(.close(identifier))
		}
		_ = await commands.flush()
		#expect(reports == [.folderUnavailable])

		try FileManager.default.removeItem(at: blocked)
		try Data().write(to: blocked)
		commands.submit(.write(first, destination, Date(), "lost"))
		_ = await commands.flush()
		#expect(reports == [.folderUnavailable, .folderUnavailable])
	}

	@Test("A logger closed while it was failing does not hold back the next report")
	func closingAFailingLogger() {
		var failures = FileLogFolderFailures()
		let destination = FileLogDestination(folder: .bookmark(Data()), relativePath: "Console")
		let failure = FileLogResult(failure: .folderUnavailable)
		let first = UUID()

		let begins = failures.beginsFailing(with: failure, of: .reopen(first, destination, Date()))
		let closes = failures.beginsFailing(with: FileLogResult(), of: .close(first))
		let beginsAgain = failures.beginsFailing(with: failure, of: .write(UUID(), destination, Date(), "lost"))

		#expect(begins)
		#expect(closes == false)
		#expect(beginsAgain)
	}

	@Test("Session banners reach disk before close, and a replacement logger starts a new session")
	func sessionBannersSurviveLoggerRelease() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let commands = FileLogCommands()
		let destination = FileLogDestination(folder: .directory(directory), relativePath: "Console")
		var settings = ChatSettings()
		settings.logToDiskIsEnabled = true
		let fixture = ChatEnvironmentFixture(settings: settings)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		for body in ["first body", "second body"] {
			session.transcriptLog.logger = FileLogger(session: session, commands: commands, destination: destination)
			var line = ChatLine()
			line.messageBody = body
			session.writeToLogFile(line)
			#expect(session.logFileSessionIsOpen)
			session.closeLogFile()
			#expect(!session.logFileSessionIsOpen)
			#expect(session.transcriptLog.logger == nil)
		}
		let drained = await withCheckedContinuation { continuation in
			commands.finish { continuation.resume(returning: $0) }
		}
		#expect(drained)
		let files = try FileManager.default.contentsOfDirectory(
			at: directory.appendingPathComponent("Console"), includingPropertiesForKeys: nil
		)
		let contents = try files.sorted { $0.path < $1.path }.map { try String(contentsOf: $0, encoding: .utf8) }
			.joined()
		let lines = contents.split(separator: "\n")
		#expect(lines.count == 14)
		let markers = lines.filter { $0.hasSuffix(String(localized: .IRC.beginSession)) ||
			$0.hasSuffix(String(localized: .IRC.endSession)) || $0.hasSuffix("body")
		}
		let expected = [
			String(localized: .IRC.beginSession), "first body",
			String(localized: .IRC.endSession),
			String(localized: .IRC.beginSession), "second body",
			String(localized: .IRC.endSession),
		]
		#expect(markers.count == expected.count)
		for (line, suffix) in zip(markers, expected) {
			#expect(line.hasSuffix(suffix))
		}
	}

	@Test("A flush on an idle stream reports success")
	func flushReportsSuccess() async {
		let sink = RecordingFileLogSink()
		let commands = FileLogCommands(sink: FileLogSinkPort { await sink.process($0) })

		#expect(await commands.flush())
	}

	@Test("A cancelled caller is released without waiting for the stream")
	func cancelledFlushReturnsFalse() async {
		let sink = RecordingFileLogSink()
		let commands = FileLogCommands(sink: FileLogSinkPort { await sink.process($0) })
		let flush = Task { await commands.flush() }
		flush.cancel()

		#expect(await flush.value == false)
	}

	@Test("A flush after the stream finished reports failure")
	func flushAfterFinishReturnsFalse() async {
		let sink = RecordingFileLogSink()
		let commands = FileLogCommands(sink: FileLogSinkPort { await sink.process($0) })
		commands.finish { _ in }

		#expect(await commands.flush() == false)
	}
}
