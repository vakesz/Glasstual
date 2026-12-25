// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Transcript files", .timeLimit(.minutes(1)))
struct FileLogSinkTests {
	@Test(
		"Idle sweep closes a file unused for longer than the limit, and subsequent writes reopen the path",
		arguments: [0, 1199, 1200, 1201, 10000], [false, true]
	)
	func idleLimitBoundary(secondsIdle: Int, written: Bool) async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let commands = FileLogCommands()
		let destination = FileLogDestination(folder: .directory(directory), relativePath: "Console")
		let identifier = UUID()
		let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(
			year: 2026,
			month: 9,
			day: 6,
			hour: 12
		)))
		if written {
			commands.submit(.write(identifier, destination, date, "before"))
		} else {
			commands.submit(.reopen(identifier, destination, date))
		}
		#expect(await commands.flush())
		let folder = directory.appendingPathComponent("Console")
		let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
			.first)
		let moved = directory.appendingPathComponent("old.txt")
		try FileManager.default.moveItem(at: file, to: moved)
		let now = date.addingTimeInterval(TimeInterval(secondsIdle))
		commands.submit(.sweep(now))
		commands.submit(.write(identifier, destination, now, "after"))
		let drained = await withCheckedContinuation { continuation in
			commands.finish { continuation.resume(returning: $0) }
		}
		#expect(drained)
		if secondsIdle > 1200 {
			#expect(try String(contentsOf: moved, encoding: .utf8) == (written ? "before\n" : ""))
			#expect(try String(contentsOf: file, encoding: .utf8) == "after\n")
		} else {
			#expect(try String(contentsOf: moved, encoding: .utf8) == (written ? "before\nafter\n" : "after\n"))
			#expect(!FileManager.default.fileExists(atPath: file.path))
		}
	}

	@Test("Rotation uses the accepted date and destination, and close/recreate appends without truncation")
	func rotationAndRecreation() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let commands = FileLogCommands()
		let destination = FileLogDestination(folder: .directory(directory), relativePath: "/Console/")
		let changed = FileLogDestination(folder: .directory(directory), relativePath: "/Renamed/")
		let identifier = UUID()
		let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(
			year: 2026,
			month: 9,
			day: 6,
			hour: 12
		)))
		commands.submit(.write(identifier, destination, date, "begin"))
		commands.submit(.write(identifier, destination, date.addingTimeInterval(86400), "next day"))
		commands.submit(.reopen(identifier, changed, date.addingTimeInterval(86400)))
		commands.submit(.write(identifier, changed, date.addingTimeInterval(86400), "renamed"))
		commands.submit(.close(identifier))
		commands.submit(.write(UUID(), changed, date.addingTimeInterval(86400), "end"))
		let drained = await withCheckedContinuation { continuation in
			commands.finish { continuation.resume(returning: $0) }
		}
		#expect(drained)
		#expect(try String(contentsOf: directory.appendingPathComponent("Console/2026-09-06.txt"), encoding: .utf8) ==
			"begin\n")
		#expect(try String(contentsOf: directory.appendingPathComponent("Console/2026-09-07.txt"), encoding: .utf8) ==
			"next day\n")
		#expect(try String(contentsOf: directory.appendingPathComponent("Renamed/2026-09-07.txt"), encoding: .utf8) ==
			"renamed\nend\n")
	}

	@Test("Open failure releases the old destination and a later write can recover")
	func openFailureAndRecovery() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let blocked = directory.appendingPathComponent("not-a-folder")
		try Data("unchanged".utf8).write(to: blocked)
		let good = FileLogDestination(folder: .directory(directory), relativePath: "Console")
		let bad = FileLogDestination(folder: .directory(blocked), relativePath: "Console")
		let sink = FileLogSink()
		let identifier = UUID()
		let date = Date()
		#expect(await sink.process(.write(identifier, good, date, "before")).succeeded)
		#expect(await sink.process(.write(identifier, bad, date, "lost")).succeeded == false)
		#expect(await sink.process(.write(identifier, good, date, "after")).succeeded)
		#expect(await sink.process(.shutdown).succeeded)
		let file = try #require(FileManager.default.contentsOfDirectory(
			at: directory.appendingPathComponent("Console"), includingPropertiesForKeys: nil
		).first)
		#expect(try String(contentsOf: file, encoding: .utf8) == "before\nafter\n")
		#expect(try String(contentsOf: blocked, encoding: .utf8) == "unchanged")
	}

	@Test("A full disk is told apart from an unreachable folder, wrapped or not")
	func failureClassification() {
		let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
		let wrapped = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
		                      userInfo: [NSUnderlyingErrorKey: full])
		#expect(FileLogFailure(full) == .outOfSpace)
		#expect(FileLogFailure(wrapped) == .outOfSpace)
		#expect(FileLogFailure(CocoaError(.fileWriteOutOfSpace)) == .outOfSpace)
		#expect(FileLogFailure(CocoaError(.fileWriteNoPermission)) == .folderUnavailable)

		var result = FileLogResult()
		result.record(CocoaError(.fileWriteNoPermission))
		#expect(result.failure == .folderUnavailable)
		result.record(full)
		result.record(CocoaError(.fileWriteNoPermission))
		#expect(result.failure == .outOfSpace)
	}
}
