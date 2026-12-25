// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// One notification name per event: a duplicate raw string means two
/// declarations that can drift, and an inline literal means a name nobody can
/// find by searching for the constant.
@MainActor
@Suite("Notification name uniqueness")
struct NotificationNameUniquenessTests {
	private static func moduleSources() -> [URL]? {
		FileManager.default.enumerator(
			at: RepositoryPaths.root.appending(path: "Sources"), includingPropertiesForKeys: nil
		)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
	}

	@Test
	func declaresEachNotificationNameOnce() throws {
		let sources = try #require(Self.moduleSources(), "the sources are not where the test expects")
		try #require(sources.isEmpty == false)

		let literal = /"(Glasstual\.[A-Za-z0-9.]+)"/
		var occurrences: [String: [String]] = [:]

		for source in sources {
			let contents = try String(contentsOf: source, encoding: .utf8)

			for match in contents.matches(of: literal) {
				occurrences[String(match.output.1), default: []].append(source.lastPathComponent)
			}
		}

		let duplicated = occurrences.filter { $0.value.count > 1 }

		#expect(duplicated.isEmpty, "notification names spelled out more than once: \(duplicated)")
	}
}
