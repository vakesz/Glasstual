// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Transcript folder access")
@MainActor
struct TranscriptFolderAccessTests {
	@Test("No chosen folder is usable, a bookmark that does not resolve is not")
	func usability() {
		let key = SettingsKeys.Logging.transcriptFolderBookmark
		let stored = key.value
		defer {
			key.value = stored
			_ = TranscriptFolderAccess.start()
		}

		#expect(TranscriptFolderAccess.setBookmark(nil))
		#expect(TranscriptFolderAccess.folderURL == nil)

		#expect(TranscriptFolderAccess.setBookmark(Data("not a bookmark".utf8)) == false)
		#expect(TranscriptFolderAccess.folderURL == nil)
	}
}
