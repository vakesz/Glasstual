// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Application metadata", .serialized)
struct ApplicationInfoTests {
	@Test("Application metadata is read straight out of the main bundle")
	func applicationMetadataMatchesMainBundle() {
		let bundle = Bundle.main

		#expect(ApplicationInfo.applicationName() == bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
		#expect(
			ApplicationInfo.applicationVersion() == bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
		)
		#expect(
			ApplicationInfo.applicationVersionShort()
				== bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
		)
		#expect(ApplicationInfo.applicationBundleIdentifier() == bundle.bundleIdentifier)
	}

	@Test("The process metadata describes a running application")
	func applicationRuntimeMetadataIsSane() {
		#expect(ApplicationInfo.timeIntervalSinceApplicationLaunch() >= 0)
		#expect(ApplicationInfo.applicationName().isEmpty == false)
	}
}
