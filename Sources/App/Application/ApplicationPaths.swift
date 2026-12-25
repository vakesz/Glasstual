// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os
import Synchronization

/// Where the application keeps its files. Every accessor here creates the
/// directory it names, so callers can write into it straight away.
nonisolated enum ApplicationPaths {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "ApplicationPaths"
	)

	/** Directories this process has already created, so an accessor read often
	 asks the file system about its directory once. A directory removed
	 underneath a running application is not a case any of these callers
	 recover from. */
	private static let ensuredDirectories = Mutex<Set<URL>>([])

	private static var fileManager: FileManager {
		.default
	}

	// MARK: - Directory creation

	static func createDirectory(at directoryURL: URL) {
		let alreadyEnsured = ensuredDirectories.withLock { ensured in
			ensured.contains(directoryURL)
		}

		if alreadyEnsured {
			return
		}

		if fileManager.fileExists(at: directoryURL) == false {
			do {
				try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
			} catch {
				/* Not remembered: a directory that could not be created has to
				 be tried again, or every later caller is told a path is ready
				 to write into when it is not. */
				logger.error(
					"Failed to create directory at path: '\(displayPath(for: directoryURL), privacy: .public)' - \(error.localizedDescription, privacy: .public)"
				)

				return
			}
		}

		ensuredDirectories.withLock { ensured in
			_ = ensured.insert(directoryURL)
		}
	}

	// MARK: - Application Specific

	private static var groupContainerURL: URL? {
		guard
			var baseURL = fileManager.containerURL(
				forSecurityApplicationGroupIdentifier: ApplicationGroup.identifier
			)
		else {
			return nil
		}

		#if DEBUG
			if let reviewDirectory = uiReviewDirectoryName {
				baseURL =
					baseURL
						.appendingPathComponent("UI Reviews", isDirectory: true)
						.appendingPathComponent(reviewDirectory, isDirectory: true)
				createDirectory(at: baseURL)
			}
		#endif

		return baseURL
	}

	static var groupContainerApplicationCaches: String? {
		groupContainerApplicationCachesURL?.path
	}

	private static var groupContainerApplicationCachesURL: URL? {
		guard let sourceURL = groupContainerURL else {
			return nil
		}

		let baseURL = sourceURL.appendingPathComponent("/Library/Caches/")
		createDirectory(at: baseURL)

		return baseURL
	}

	static var applicationSupportURL: URL? {
		guard
			var basePath = firstSearchPath(
				for: .applicationSupportDirectory,
				appending: "/Glasstual/"
			)
		else {
			return nil
		}

		basePath = applyUIReviewDirectory(toPath: basePath)

		guard let baseURL = fileURL(forPath: basePath) else {
			return nil
		}

		createDirectory(at: baseURL)

		return baseURL
	}

	static var groupContainerApplicationSupportURL: URL? {
		guard let sourceURL = groupContainerURL else {
			return nil
		}

		let baseURL = sourceURL.appendingPathComponent("/Library/Application Support/Glasstual/")
		createDirectory(at: baseURL)

		return baseURL
	}

	static var customScriptsURL: URL? {
		#if DEBUG
			if ProcessInfo.processInfo.environment["GLASSTUAL_UI_REVIEW_DIRECTORY"] != nil,
			   let supportURL = groupContainerApplicationSupportURL
			{
				let baseURL = supportURL.appendingPathComponent("Scripts", isDirectory: true)
				createDirectory(at: baseURL)

				return baseURL
			}
		#endif

		return fileURL(forPath: firstSearchPath(for: .applicationScriptsDirectory))
	}

	// MARK: - System Specific

	static var systemDiagnosticReportsURL: URL {
		URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true)
	}

	// MARK: - User Specific

	static var userDiagnosticReportsURL: URL {
		userHomeURL.appendingPathComponent("/Library/Logs/DiagnosticReports")
	}

	/// The Downloads folder, or in a Debug review run a `Downloads` folder of
	/// the run's own, so a test transfer never lands among the person's files.
	static var userDownloadsURL: URL? {
		#if DEBUG
			if uiReviewDirectoryName != nil, let reviewURL = groupContainerURL {
				let baseURL = reviewURL.appendingPathComponent("Downloads", isDirectory: true)
				createDirectory(at: baseURL)

				return baseURL
			}
		#endif

		return firstSearchPath(for: .downloadsDirectory).map { URL(fileURLWithPath: $0, isDirectory: true) }
	}

	/// Where file dialogs open in a Debug review run: a `Transfers` folder of
	/// the run's own, so an Accessibility client driving the dialog never sees
	/// the person's folders. `nil` otherwise, which leaves the choice to the system.
	static var reviewFileDialogURL: URL? {
		#if DEBUG
			if uiReviewDirectoryName != nil, let reviewURL = groupContainerURL {
				let baseURL = reviewURL.appendingPathComponent("Transfers", isDirectory: true)
				createDirectory(at: baseURL)

				return baseURL
			}
		#endif

		return nil
	}

	private static var userHomeURL: URL {
		FileManager.URLOfHomeDirectoryOutsideSandbox
	}

	// MARK: - Helpers

	private static func firstSearchPath(
		for directory: FileManager.SearchPathDirectory,
		appending suffix: String? = nil
	) -> String? {
		guard let firstURL = FileManager.default.urls(for: directory, in: .userDomainMask).first else {
			return nil
		}
		let firstPath = firstURL.path

		guard let suffix else {
			return firstPath
		}

		return (firstPath as NSString).appendingPathComponent(suffix)
	}

	private static func fileURL(forPath path: String?) -> URL? {
		guard let path else {
			return nil
		}

		return URL(fileURLWithPath: path, isDirectory: true)
	}

	private static func displayPath(for url: URL) -> String {
		url.standardizedTildePath ?? url.path
	}

	private static func applyUIReviewDirectory(toPath basePath: String) -> String {
		#if DEBUG
			guard let reviewDirectory = uiReviewDirectoryName else {
				return basePath
			}

			return ((basePath as NSString).appendingPathComponent("UI Reviews") as NSString)
				.appendingPathComponent(reviewDirectory)
		#else
			return basePath
		#endif
	}

	#if DEBUG
		/** Removes the review run's directories from the group container and
		 Application Support. Returns whether both are gone; does nothing
		 outside a review run. */
		@discardableResult
		static func removeUIReviewDirectories() -> Bool {
			guard let reviewDirectory = uiReviewDirectoryName else { return true }
			var directories: [URL] = []
			if let container = fileManager.containerURL(
				forSecurityApplicationGroupIdentifier: ApplicationGroup.identifier
			) {
				directories.append(
					container
						.appendingPathComponent("UI Reviews", isDirectory: true)
						.appendingPathComponent(reviewDirectory, isDirectory: true)
				)
			}
			if let supportPath = firstSearchPath(for: .applicationSupportDirectory, appending: "/Glasstual/") {
				directories.append(URL(fileURLWithPath: applyUIReviewDirectory(toPath: supportPath), isDirectory: true))
			}
			var removedAll = true
			for directory in directories where fileManager.fileExists(atPath: directory.path) {
				do {
					try fileManager.removeItem(at: directory)
				} catch {
					removedAll = false
				}
			}
			return removedAll
		}

		private static var uiReviewDirectoryName: String? {
			let reviewDirectory = ProcessInfo.processInfo.environment["GLASSTUAL_UI_REVIEW_DIRECTORY"] ?? ""

			guard reviewDirectory.isEmpty == false else {
				return nil
			}

			return (reviewDirectory as NSString).lastPathComponent
		}
	#endif
}
