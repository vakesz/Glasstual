// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The folder a transcript is filed under, by what kind of conversation it is.

 The strings are folder names on the user's disk, so they stay as they are
 spelled there whatever the Swift vocabulary around them becomes. */
nonisolated enum TranscriptFolderName {
	static let console = "Console"
	static let channel = "Channels"
	static let direct = "Queries"
}

/** What kind of conversation a transcript folder holds, read back from the
 folder's name.

 The inverse of the folders ``TranscriptPath`` writes, for the log viewer: the
 names are the ones on disk, shared with the writer so the two cannot drift. */
nonisolated enum TranscriptKind: CaseIterable, Sendable {
	case console
	case channel
	case direct

	init?(folderName: String) {
		guard let kind = Self.allCases.first(where: { $0.folderName == folderName }) else { return nil }
		self = kind
	}

	var folderName: String {
		switch self {
		case .console: TranscriptFolderName.console
		case .channel: TranscriptFolderName.channel
		case .direct: TranscriptFolderName.direct
		}
	}
}

/** The connection folder a transcript is filed under: `Name (abcde)`, the
 connection's name and the first five characters of its identifier. */
nonisolated struct TranscriptServerFolder: Hashable, Sendable {
	let name: String
	/// The identifier prefix, empty when the folder was not written by this
	/// application and carries none.
	let identifier: String

	init(folderName: String) {
		guard folderName.hasSuffix(")"),
		      let open = folderName.range(of: " (", options: .backwards)
		else {
			name = folderName
			identifier = ""
			return
		}

		let candidate = folderName[open.upperBound ..< folderName.index(before: folderName.endIndex)]
		guard candidate.isEmpty == false, candidate.count <= 5, candidate.allSatisfy(\.isHexDigit) else {
			name = folderName
			identifier = ""
			return
		}

		name = String(folderName[..<open.lowerBound])
		identifier = String(candidate)
	}
}
