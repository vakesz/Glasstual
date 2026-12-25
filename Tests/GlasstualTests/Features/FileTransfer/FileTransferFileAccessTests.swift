// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Synchronization
import Testing

@MainActor
@Suite("File transfer file access")
struct FileTransferFileAccessTests {
	/// The folders whose access has begun and not ended.
	private final class OpenFolders: Sendable {
		private let names = Mutex<[String]>([])

		var all: [String] {
			names.withLock { $0 }
		}

		@MainActor
		func lease(_ url: URL) -> FileTransferAccessLease {
			FileTransferAccessLease(
				url: url,
				startAccess: { url in
					names.withLock { $0.append(url.lastPathComponent) }
					return true
				},
				stopAccess: { [self] url in names.withLock { $0.removeAll { $0 == url.lastPathComponent } } }
			)
		}
	}

	private func file(in folder: String) -> FileTransferLocalFile {
		let accessURL = URL(fileURLWithPath: "/\(folder)", isDirectory: true)
		return FileTransferLocalFile(url: accessURL.appendingPathComponent("file"), accessURL: accessURL)
	}

	/// Building another row's menu asks for a share while the first may still
	/// be reading its file.
	@Test("Sharing from a second folder keeps the first one's access until the window closes")
	func sharesAccumulate() {
		let folders = OpenFolders()
		let access = FileTransferFileAccess(lease: folders.lease)

		#expect(access.share([file(in: "first")]).map(\.path) == ["/first/file"])
		_ = access.share([file(in: "second"), file(in: "first")])
		#expect(folders.all == ["first", "second"])

		access.releaseShareAccess()
		#expect(folders.all.isEmpty)
	}
}
