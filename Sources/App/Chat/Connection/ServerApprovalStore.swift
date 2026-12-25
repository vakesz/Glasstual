// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// What the user agreed to for one server although Glasstual would refuse it.
struct ServerApproval: Equatable {
	/// SHA-256 of the DER of the one certificate accepted although its chain failed.
	var certificateFingerprint: Data?
	/// Whether cipher suites without forward secrecy may be offered.
	var allowsLegacyCipherSuites = false
}

/** The approvals the user gave, by server and port.

 They are kept in the settings and never leave this Mac: the key is excluded
 from export and import, so a settings file cannot bring trust with it. An entry
 that does not read back whole is ignored, which asks the user again. */
@Observable
final class ServerApprovalStore {
	private enum Field {
		static let certificateFingerprint = "certificateSHA256"
		static let allowsLegacyCipherSuites = "allowsLegacyCipherSuites"
	}

	/// The length of a SHA-256 digest.
	private static let fingerprintLength = 32

	@ObservationIgnored private let userDefaults: UserDefaults?
	private var approvals: [String: ServerApproval] = [:]

	init(userDefaults: UserDefaults?) {
		self.userDefaults = userDefaults

		load()
	}

	func approval(forHost host: String, port: UInt16) -> ServerApproval? {
		approvals[Self.key(forHost: host, port: port)]
	}

	/// Accepts this certificate for the server, in place of any accepted before.
	func rememberCertificate(fingerprint: Data, forHost host: String, port: UInt16) {
		approvals[Self.key(forHost: host, port: port), default: ServerApproval()].certificateFingerprint = fingerprint
		save()
	}

	func allowLegacyCipherSuites(forHost host: String, port: UInt16) {
		approvals[Self.key(forHost: host, port: port), default: ServerApproval()].allowsLegacyCipherSuites = true
		save()
	}

	/// Drops everything approved for the server. A connection that is already
	/// open keeps what it was opened with.
	func forget(host: String, port: UInt16) {
		guard approvals.removeValue(forKey: Self.key(forHost: host, port: port)) != nil else { return }
		save()
	}

	/** The key one server's approval is stored under, `irc.example.org:6697` or
	 `[2001:db8::1]:6697`.

	 An approval is about a server, not about a spelling of its name: the case,
	 the root dot and the brackets around an IPv6 literal make no difference. */
	static func key(forHost host: String, port: UInt16) -> String {
		var host = host.lowercased(with: Locale(identifier: "en_US_POSIX"))
		while host.hasSuffix(".") {
			host.removeLast()
		}
		if host.contains(":"), host.hasPrefix("[") == false {
			host = "[\(host)]"
		}
		return "\(host):\(port)"
	}

	private func load() {
		let stored = userDefaults?.propertyListValue(for: SettingsKeys.Connection.serverApprovals)?.dictionary ?? [:]
		approvals = stored.compactMapValues(Self.approval(from:))
	}

	private static func approval(from value: PropertyListValue) -> ServerApproval? {
		guard let fields = value.dictionary else { return nil }
		var approval = ServerApproval()
		if let stored = fields[Field.certificateFingerprint] {
			guard let fingerprint = stored.data, fingerprint.count == fingerprintLength else { return nil }
			approval.certificateFingerprint = fingerprint
		}
		if let stored = fields[Field.allowsLegacyCipherSuites] {
			guard case let .boolean(allowed) = stored else { return nil }
			approval.allowsLegacyCipherSuites = allowed
		}
		return approval == ServerApproval() ? nil : approval
	}

	private func save() {
		let stored = approvals.mapValues { approval in
			var fields: [String: PropertyListValue] = [:]
			fields[Field.certificateFingerprint] = approval.certificateFingerprint.map(PropertyListValue.data)
			if approval.allowsLegacyCipherSuites {
				fields[Field.allowsLegacyCipherSuites] = .boolean(true)
			}
			return PropertyListValue.dictionary(fields)
		}
		userDefaults?.setPropertyListValue(.dictionary(stored), for: SettingsKeys.Connection.serverApprovals)
	}
}
