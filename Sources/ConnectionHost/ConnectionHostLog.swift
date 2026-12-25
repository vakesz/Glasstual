// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

/// The service's loggers, under its own bundle identifier so that its messages
/// stay apart from the application's.
enum ConnectionHostLog {
	static let connection = Logger(subsystem: subsystem, category: "Connection")
	static let listener = Logger(subsystem: subsystem, category: "Listener")

	private static let subsystem = Bundle.main.bundleIdentifier ?? "com.vakesz.glasstual.IRCConnectionHost"
}
