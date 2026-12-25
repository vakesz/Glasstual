// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The `os.Logger` subsystem every logger in the application names.
///
/// One declaration rather than a literal per logger: log queries select the
/// product's messages with `subsystem BEGINSWITH "com.vakesz"`, and a fallback
/// spelled anything else would hide an error or fault from them.
nonisolated enum LogSubsystem {
	/// The running product's bundle identifier. The fallback is only reached by
	/// a process with no `Info.plist`.
	static let current = Bundle.main.bundleIdentifier ?? application

	/// The application's subsystem, named rather than read from the running
	/// bundle.
	static let application = "com.vakesz.glasstual"
}
