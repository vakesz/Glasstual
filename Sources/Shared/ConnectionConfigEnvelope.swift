// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

/** Carries a `ConnectionConfig` across the XPC boundary.

 `NSXPCConnection` speaks `NSSecureCoding`, which a value type cannot conform
 to, so the encoded configuration travels as one `Data` blob inside this
 envelope rather than as a class with a property per setting.

 A configuration that does not decode whole, or that ``ConnectionConfig/validate()``
 refuses, makes no envelope: nothing is filled in for the sender, so a setting
 that was lost on the way can never become a weaker one.

 The explicit Objective-C name is the archive's, for the reason
 `SecureConnectionInformation` spells out: this file compiles into both targets,
 so without one the class is named after whichever of them encoded it. */
@objc(RemoteConnectionConfigEnvelope)
final nonisolated class ConnectionConfigEnvelope: NSObject, NSSecureCoding { // nonisolated: immutable
	private static let configurationCodingKey = "config"

	private static let logger = Logger(
		subsystem: Bundle.main.bundleIdentifier ?? "com.vakesz.glasstual", category: "ConnectionConfig"
	)

	let config: ConnectionConfig

	init(config: ConnectionConfig) {
		self.config = config

		super.init()
	}

	/// Round-trips the envelope through secure coding, reporting whether the
	/// host would be able to read it. Lets the caller fail fast instead of
	/// waiting for a callback that never comes.
	static func roundTrip(_ envelope: ConnectionConfigEnvelope) -> ConnectionConfig? {
		guard let data = try? NSKeyedArchiver.archivedData(withRootObject: envelope, requiringSecureCoding: true),
		      let decoded = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ConnectionConfigEnvelope.self, from: data)
		else {
			return nil
		}
		return decoded.config
	}

	static var supportsSecureCoding: Bool {
		true
	}

	init?(coder: NSCoder) {
		guard let data = coder.decodeObject(of: NSData.self, forKey: Self.configurationCodingKey) as Data? else {
			Self.logger.error("A connection configuration envelope carried no configuration")

			return nil
		}

		do {
			let config = try PropertyListDecoder().decode(ConnectionConfig.self, from: data)
			try config.validate()
			self.config = config
		} catch {
			/* The configuration holds a server name and a password, and a decoding
			 error can quote either. */
			Self.logger.error("Refused a connection configuration: \(error, privacy: .private)")

			return nil
		}

		super.init()
	}

	func encode(with coder: NSCoder) {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary

		do {
			try coder.encode(encoder.encode(config), forKey: Self.configurationCodingKey)
		} catch {
			Self.logger.error("Could not encode a connection configuration: \(error, privacy: .private)")
		}
	}
}
