// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation
@testable import Glasstual
import Synchronization
import Testing

/// Setting a history file that cannot be read aside, and starting over.
@MainActor
@Suite("Starting new history")
struct ScrollbackStartNewHistoryTests {
	private static let filename = "damaged.sqlite"
	private static let contents = Data("not a database".utf8)

	private struct Fixture {
		let directory: URL
		let history: Scrollback
		let session: ScrollbackSession
		let remembered: @Sendable () -> String?
		let unreadable: @MainActor () -> Bool
	}

	private func fixture(
		contents: Data? = Self.contents,
		makeStack: ScrollbackStore.MakeStack? = nil
	) throws -> Fixture {
		let directory = try ScrollbackFixture.makeDirectory(prefix: "scrollback-new-")
		try contents?.write(to: directory.appendingPathComponent(Self.filename))
		let remembered = RememberedFilename(Self.filename)
		let store = ScrollbackStore(
			filenameSetting: ScrollbackFilenameSetting(load: { remembered.value }, save: { remembered.value = $0 }),
			makeStack: makeStack
		)
		let recovery = ScrollbackStorageRecovery()
		let session = ScrollbackSession(
			store: store,
			databaseDirectory: { directory.path },
			reportFailure: { recovery.storageFailure = $0 },
			noteUnreadable: { recovery.canStartNewHistory = $0 }
		)
		return Fixture(
			directory: directory, history: Scrollback(session: session), session: session,
			remembered: { remembered.value }, unreadable: { recovery.canStartNewHistory }
		)
	}

	/// Every file below the set-aside folder.
	private func setAside(in directory: URL) throws -> [URL] {
		let folder = directory.appendingPathComponent(ScrollbackDatabaseFiles.setAsideFolderName, isDirectory: true)
		guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
		return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
			.flatMap { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
	}

	@Test("The unreadable file is kept, byte for byte, and a new store takes lines")
	func unreadableFileIsSetAside() async throws {
		let fixture = try fixture()
		defer { try? FileManager.default.removeItem(at: fixture.directory) }
		#expect(await fixture.session.retryLoading() == false)
		#expect(fixture.unreadable())

		#expect(await fixture.history.startNewHistory())

		#expect(fixture.unreadable() == false)
		let kept = try setAside(in: fixture.directory)
		#expect(kept.map(\.lastPathComponent) == [Self.filename])
		#expect(try kept.map { try Data(contentsOf: $0) } == [Self.contents])
		#expect(fixture.remembered() != Self.filename)
		#expect(await fixture.session.writeEntry(ScrollbackFixture.entry("first")) == .accepted)
		#expect(await fixture.session.prepareForTermination() == .saved)
	}

	@Test("A file that cannot be moved stays where it is, with the reason shown")
	func failedMoveChangesNothing() async throws {
		let fixture = try fixture()
		defer { try? FileManager.default.removeItem(at: fixture.directory) }
		#expect(await fixture.session.retryLoading() == false)
		// A file where the folder belongs.
		let obstacle = fixture.directory.appendingPathComponent(ScrollbackDatabaseFiles.setAsideFolderName)
		try Data().write(to: obstacle)

		#expect(await fixture.history.startNewHistory() == false)

		#expect(fixture.history.recovery.storageFailure != nil)
		#expect(fixture.remembered() == Self.filename)
		#expect(try Data(contentsOf: fixture.directory.appendingPathComponent(Self.filename)) == Self.contents)
	}

	@Test("When one file of a store cannot be moved, those already moved go back")
	func partialMoveIsUndone() throws {
		let directory = try ScrollbackFixture.makeDirectory(prefix: "scrollback-new-")
		defer { try? FileManager.default.removeItem(at: directory) }
		let destination = directory.appendingPathComponent("aside", isDirectory: true)
		try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
		let url = directory.appendingPathComponent(Self.filename)
		for suffix in ["", "-wal"] {
			try Data(suffix.utf8).write(to: URL(fileURLWithPath: url.path + suffix))
		}
		try Data().write(to: destination.appendingPathComponent(Self.filename + "-wal"))

		#expect(throws: (any Error).self) { try ScrollbackDatabaseFiles(url: url).move(into: destination) }

		#expect(FileManager.default.fileExists(atPath: url.path))
		#expect(FileManager.default.fileExists(atPath: url.path + "-wal"))
	}

	@Test("A failure that is not the file's fault does not offer to replace it", arguments: [
		CocoaError.Code.fileReadNoPermission, .fileWriteOutOfSpace, .fileLocking,
	])
	func otherFailuresKeepTheFile(_ code: CocoaError.Code) async throws {
		let fixture = try fixture(makeStack: { _ in throw CocoaError(code) })
		defer { try? FileManager.default.removeItem(at: fixture.directory) }
		#expect(await fixture.session.retryLoading() == false)

		#expect(fixture.unreadable() == false)
		#expect(await fixture.session.setAsideDatabase() == .unavailable)
		#expect(fixture.remembered() == Self.filename)
	}

	@Test("Damage SQLite reports is recognized wherever Core Data puts the code")
	func damageIsRecognized() {
		let damaged = NSError(domain: NSSQLiteErrorDomain, code: 11)
		let busy = NSError(domain: NSSQLiteErrorDomain, code: 5)
		func outcome(_ info: [String: Any]) -> ScrollbackOpenOutcome {
			.failed(NSError(domain: NSCocoaErrorDomain, code: CocoaError.Code.persistentStoreOpen.rawValue, userInfo: info))
		}

		#expect(outcome([NSUnderlyingErrorKey: damaged]).isUnreadable)
		#expect(outcome([NSSQLiteErrorDomain: 26]).isUnreadable)
		#expect(outcome([NSUnderlyingErrorKey: busy]).isUnreadable == false)
		#expect(outcome([:]).isUnreadable == false)
	}

	@Test("An open store is not set aside")
	func openStoreRefuses() async throws {
		let fixture = try fixture(contents: nil)
		defer { try? FileManager.default.removeItem(at: fixture.directory) }
		#expect(await fixture.session.retryLoading())

		#expect(await fixture.session.setAsideDatabase() == .unavailable)
		#expect(fixture.remembered() == Self.filename)
		#expect(await fixture.session.prepareForTermination() == .saved)
	}
}

/// A name the store reads and replaces from its own isolation.
private final nonisolated class RememberedFilename: Sendable { // nonisolated: immutable
	private let storage: Mutex<String?>

	init(_ value: String?) {
		storage = Mutex(value)
	}

	var value: String? { // nonisolated: guarded
		get { storage.withLock { $0 } }
		set { storage.withLock { $0 = newValue } }
	}
}
