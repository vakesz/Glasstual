// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os
import Synchronization

/// The filename extension an installable script carries.
nonisolated enum ResourceDocumentKind {
	static let scriptFilenameExtension = "scpt"
}

/// The bundled property list of fixed word lists, and the keys read from it.
nonisolated enum StaticStoreResource {
	static let name = "StaticStore"
	static let spellingIgnoresKey = "Spelling Ignores"
	static let forbiddenScriptCommandsKey = "Forbidden Script Commands"
	static let nickServNeedsIdentificationTokensKey = "NickServ Needs Identification Tokens"
	static let nickServIdentifiedTokensKey = "NickServ Identified Tokens"
}

/// Reading the property lists the application bundle ships with.
nonisolated enum BundleResources {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "BundleResources"
	)

	/// The bundled property lists this process has already read, by name, as the
	/// bytes they were read from. Bytes are `Sendable` and parsed objects are not.
	static let resourceFileContents = Mutex<[String: Data]>([:])

	// MARK: - Loading

	/// The array under `key` in `name`.plist, or the whole property list when
	/// `key` is nil.
	static func array(
		fromResources name: String,
		key: String? = nil,
		cacheValue: Bool = true
	) -> [PropertyListValue]? {
		propertyList(fromResources: name, key: key, cacheContents: cacheValue)
			.flatMap { [PropertyListValue](propertyList: $0) }
	}

	private static func propertyList(
		fromResources name: String,
		key: String?,
		cacheContents: Bool
	) -> Any? {
		guard let resourceURL = Bundle.main.url(forResource: name, withExtension: "plist") else {
			logger.error("Resource '\(name, privacy: .public)' was not found.")

			return nil
		}

		guard let fileContents = fileContents(of: resourceURL, name: name, cache: cacheContents)
		else {
			return nil
		}

		let rootObject: Any

		do {
			rootObject = try PropertyListSerialization.propertyList(from: fileContents, options: [], format: nil)
		} catch {
			logger.fault(
				"Resource '\(Self.displayPath(for: resourceURL), privacy: .public)' could not be parsed as a property list with error: \(error.localizedDescription, privacy: .public)"
			)

			return nil
		}

		guard let key else {
			return rootObject
		}

		guard let dictionary = [String: PropertyListValue](propertyList: rootObject) else {
			logger.error(
				"Contents of resource '\(Self.displayPath(for: resourceURL), privacy: .public)' is not a dictionary. Cannot locate value of 'key' in other formats."
			)

			return nil
		}

		return dictionary[key]?.propertyListObject
	}

	private static func fileContents(of resourceURL: URL, name: String, cache: Bool) -> Data? {
		if cache, let cached = resourceFileContents.withLock({ $0[name] }) {
			return cached
		}

		let fileContents: Data

		do {
			fileContents = try Data(contentsOf: resourceURL)
		} catch {
			logger.error(
				"Resource '\(Self.displayPath(for: resourceURL), privacy: .public)' could not be read with error: \(error.localizedDescription, privacy: .public)"
			)

			return nil
		}

		if cache {
			resourceFileContents.withLock { contents in
				contents[name] = fileContents
			}
		}

		return fileContents
	}

	private static func displayPath(for url: URL) -> String {
		url.standardizedTildePath ?? url.path
	}
}
