// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Application delegate")
struct ApplicationDelegateTests {
	/// AppKit may restore a window before launching finishes, and a restored
	/// window may read any setting or log file.
	@Test("The settings are registered before the transcript folder is opened, and neither before the launch asks")
	func settingsComeFirst() {
		var steps: [String] = []
		let delegate = ApplicationDelegate(
			services: AppServices(),
			registerSettings: { steps.append("settings") },
			startFolderAccess: {
				steps.append("folder")
				return true
			}
		)
		#expect(steps.isEmpty)
		#expect(delegate.chatSession == nil)
		#expect(delegate.mainWindow == nil)

		delegate.prepareSettings()

		#expect(steps == ["settings", "folder"])
	}

	@Test("Preparing the settings makes none of the objects that read them")
	func preparingMakesNothingElse() {
		let services = AppServices()
		let delegate = ApplicationDelegate(services: services, registerSettings: {}, startFolderAccess: { true })

		delegate.prepareSettings()

		#expect(services.madeLazyObjects.isEmpty)
	}
}
