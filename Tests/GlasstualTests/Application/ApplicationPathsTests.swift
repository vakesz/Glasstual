// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Application paths")
struct ApplicationPathsTests {
	@Test("System diagnostic reports are the shared ones")
	func systemReportLocation() {
		#expect(ApplicationPaths.systemDiagnosticReportsURL.path == "/Library/Logs/DiagnosticReports")
	}

	@Test("An explicitly named directory is created on demand")
	func applicationPathsCreateExplicitDirectory() throws {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("GlasstualPathTests-\(UUID().uuidString)", isDirectory: true)

		#expect(FileManager.default.fileExists(atPath: directory.path) == false)

		ApplicationPaths.createDirectory(at: directory)

		#expect(FileManager.default.fileExists(atPath: directory.path))
		try FileManager.default.removeItem(at: directory)
		#expect(FileManager.default.fileExists(atPath: directory.path) == false)
	}

	/// A path counts as ensured only once its directory exists.
	@Test("A directory that could not be created is created on the next call")
	func applicationPathsRetryADirectoryTheyCouldNotCreate() throws {
		let fileManager = FileManager.default
		let blocker = fileManager.temporaryDirectory
			.appendingPathComponent("GlasstualPathTests-\(UUID().uuidString)", isDirectory: false)
		let directory = blocker.appendingPathComponent("directory", isDirectory: true)
		defer { try? fileManager.removeItem(at: blocker) }

		/* A directory cannot be made inside a regular file. */
		try Data().write(to: blocker)

		ApplicationPaths.createDirectory(at: directory)

		#expect(fileManager.fileExists(atPath: directory.path) == false)

		try fileManager.removeItem(at: blocker)

		ApplicationPaths.createDirectory(at: directory)

		#expect(fileManager.fileExists(atPath: directory.path))
	}
}
