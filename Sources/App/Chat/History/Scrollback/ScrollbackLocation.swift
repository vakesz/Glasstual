// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The folder the history database is kept in, and the one an earlier build
/// kept it in, from which it is moved once.
nonisolated struct ScrollbackLocation: Equatable, Sendable {
	let directory: String
	var previousDirectory: String?

	/// Where a database called `filename` may be open from.
	func candidates(named filename: String) -> [URL] {
		[directory, previousDirectory].compactMap(\.self).map { Self.url(of: filename, in: $0) }
	}

	/// The database called `filename` to open, moved here first if it is still
	/// in the previous folder.
	func databaseURL(named filename: String, progress: @escaping @Sendable (Double) -> Void) -> URL {
		guard let previousDirectory else { return Self.url(of: filename, in: directory) }
		return ScrollbackStoreRelocation(
			filename: filename, from: previousDirectory, to: directory, progress: progress
		).databaseURL()
	}

	private static func url(of filename: String, in directory: String) -> URL {
		URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(filename)
	}

	/// The application's own database: with its support files, moved there from
	/// the folder of caches, which the system may empty.
	static var standard: ScrollbackLocation? {
		guard let directory = ApplicationPaths.groupContainerApplicationSupportURL?.path else { return nil }
		return ScrollbackLocation(
			directory: directory,
			previousDirectory: ApplicationPaths.groupContainerApplicationCaches
		)
	}
}
