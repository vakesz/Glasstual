// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import os

nonisolated enum ApplicationInfo {
	static func applicationName() -> String {
		bundleValue(for: "CFBundleName")
	}

	static func applicationVersion() -> String {
		bundleValue(for: "CFBundleVersion")
	}

	static func applicationVersionShort() -> String {
		bundleValue(for: "CFBundleShortVersionString")
	}

	static func applicationBundleIdentifier() -> String {
		guard let identifier = Bundle.main.bundleIdentifier, !identifier.isEmpty else {
			Logger(subsystem: LogSubsystem.current, category: "ApplicationInfo")
				.fault("The generated Info.plist is missing CFBundleIdentifier")
			return "com.vakesz.glasstual.fallback"
		}

		return identifier
	}

	static func applicationLaunchDate() -> Date? {
		NSRunningApplication.current.launchDate
	}

	static func timeIntervalSinceApplicationLaunch() -> TimeInterval {
		guard let launchDate = applicationLaunchDate() else {
			return 0
		}

		return -launchDate.timeIntervalSinceNow
	}

	private static func bundleValue(for key: String) -> String {
		Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
	}
}
