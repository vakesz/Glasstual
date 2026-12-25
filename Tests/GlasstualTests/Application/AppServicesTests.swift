// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

extension AppServices {
	private var lazyObjects: [(name: String, isMade: Bool)] {
		let prefix = "$__lazy_storage_$_"
		return Mirror(reflecting: self).children.compactMap { child in
			guard let label = child.label, label.hasPrefix(prefix) else { return nil }
			return (String(label.dropFirst(prefix.count)), Mirror(reflecting: child.value).children.isEmpty == false)
		}
	}

	/// The names of the objects that wait for the launch or a command.
	var lazyObjectNames: Set<String> {
		Set(lazyObjects.map(\.name))
	}

	/// The names of those that have been made.
	var madeLazyObjects: Set<String> {
		Set(lazyObjects.filter(\.isMade).map(\.name))
	}
}

@MainActor
@Suite("App services")
struct AppServicesTests {
	/// The delegate makes the services before the default settings are
	/// registered, so what reads the settings, the keychain or the disk waits.
	@Test("Making the services makes nothing that reads the settings, the keychain or the disk")
	func initIsLazy() {
		let services = AppServices()

		#expect(services.lazyObjectNames.isSuperset(of: [
			"appearance", "theme", "transcriptSettings", "scrollback", "chatServices", "scripts", "notifications",
			"messageRules", "mentions", "drafts",
		]))
		#expect(services.madeLazyObjects.isEmpty)
	}

	@Test("Everything of one application shares the same live objects")
	func dependenciesShareOneObject() throws {
		let services = TestAppServices.make()
		let chatSession = try #require(services.chatSession)
		let commands = try #require(services.menuController)
		let window = services.mainWindowDependencies(drawing: chatSession, commands: commands)
		let settings = services.makeSettingsModel()

		#expect(window.transcript.theme === services.theme)
		#expect(window.transcript.settings === services.transcriptSettings)
		#expect(window.transcript.scrollback === services.chatServices.scrollback)
		#expect(window.promptRegistry === services.prompts.registry)
		#expect(settings.themeStore === services.theme)
		#expect(settings.fileTransfers === services.fileTransfers)
	}

	/// The objects read the services through closures the services keep.
	@Test("The services are released with everything made in them")
	func releasesServices() {
		weak var released: AppServices?
		autoreleasepool {
			let services = TestAppServices.make()
			released = services
			_ = services.settingsReloads
			_ = services.settingsTransfer
			_ = services.connectionRequests
			_ = services.sessionWindows
			_ = services.commandPalette
			_ = services.scrollbackSearch
			_ = services.mentionsWindow
			_ = services.configurationCommands
			_ = services.linkHandler
			_ = services.conversationIndex
			_ = services.makeSettingsModel()
			_ = services.makeOnboardingModel()
			#expect(released != nil)
		}
		#expect(released == nil)
	}

	@Test("A closed window and its menu controller are released, and the services after them")
	func releasesWindowAndMenuController() {
		weak var releasedServices: AppServices?
		weak var releasedWindow: MainWindow?
		weak var releasedController: MenuActionController?
		let originalMainMenu = NSApp.mainMenu
		let originalServicesMenu = NSApp.servicesMenu
		let originalWindowsMenu = NSApp.windowsMenu
		let originalHelpMenu = NSApp.helpMenu
		autoreleasepool {
			let services = TestAppServices.make()
			let controller = MenuActionController(services: services)
			services.menuController = controller
			let window = MainWindow(
				contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
				styleMask: .titled, backing: .buffered, defer: false, services: services
			)
			window.isReleasedWhenClosed = false
			services.mainWindow = window
			releasedServices = services
			releasedWindow = window
			releasedController = controller
			window.close()
			NSApp.mainMenu = originalMainMenu
			NSApp.servicesMenu = originalServicesMenu
			NSApp.windowsMenu = originalWindowsMenu
			NSApp.helpMenu = originalHelpMenu
		}
		#expect(releasedWindow == nil)
		#expect(releasedController == nil)
		#expect(releasedServices == nil)
	}
}
