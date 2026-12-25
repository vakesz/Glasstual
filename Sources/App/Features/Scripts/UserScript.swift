// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One user script the application can run as a command.
nonisolated struct UserScript: Equatable, Sendable {
	enum Kind: Sendable {
		case appleScript
		case unixExecutable
	}

	let url: URL
	let kind: Kind

	init?(url: URL) {
		guard url.isFileURL,
		      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
		      values.isRegularFile == true, values.isSymbolicLink != true
		else { return nil }
		if url.pathExtension.lowercased() == "scpt" {
			kind = .appleScript
		} else if FileManager.default.isExecutableFile(atPath: url.path) {
			kind = .unixExecutable
		} else {
			return nil
		}
		self.url = url
	}
}
