// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreServices
import Foundation
import os

/** The quarantine mark a file received over DCC carries.

 A sandboxed process does not get `com.apple.quarantine` on files it creates
 unless its Info.plist opts in with `LSFileQuarantineEnabled`, and this app does
 not opt in for every file it writes. The bytes of a DCC transfer come from a
 stranger, so Gatekeeper and Launch Services must be told that it is a download:
 each received file is marked here, one file at a time. */
enum DCCQuarantine {
	/** What the mark says about every download: that this app wrote it, and that
	 it came from somewhere other than a browser or a mail message.

	 It names no origin. The system keeps none for a sandboxed app, and asking
	 it to makes Launch Services look for a database the sandbox denies. */
	private static let properties: [String: Any] = [
		kLSQuarantineAgentNameKey as String: "Glasstual",
		kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
	]

	/// Marks the file at `url`. A file that cannot be marked is logged and left
	/// as it is: the transfer already succeeded and is not undone for it.
	static func apply(to url: URL) -> Bool {
		var values = URLResourceValues()
		values.quarantineProperties = properties
		var target = url

		do {
			try target.setResourceValues(values)
			return true
		} catch {
			let failure = error as NSError
			DirectConnectionLog.transfer.error(
				"Could not quarantine a received file: \(failure.domain, privacy: .public) \(failure.code, privacy: .public): \(failure.localizedDescription, privacy: .private)"
			)
			return false
		}
	}
}
