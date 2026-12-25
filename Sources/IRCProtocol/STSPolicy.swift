// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What a server's STS offer amounted to.
public nonisolated enum STSPolicyAction: Sendable, Equatable {
	/// Nothing to do: no offer, or one that has to be ignored.
	case none

	/// The connection should be reopened, secured, on this port.
	case upgrade(port: UInt16)

	/// The server asks for this port, but the last attempt to use it failed a
	/// moment ago, so the connection stays unencrypted.
	case upgradeWithheld(port: UInt16)

	/// A policy with this scope was stored.
	case stored(STSPolicyScope)

	/// The host's stored policy was withdrawn.
	case cleared
}

/// What a stored policy pins.
///
/// A policy learned over IRC names the TLS IRC port the server proved it serves.
/// One learned over a WebSocket only proves TLS: the port it arrived on is an
/// HTTPS port, so every entry for the host keeps its own port and gains TLS.
public nonisolated enum STSPolicyScope: Sendable, Equatable {
	/// TLS IRC on this port.
	case port(UInt16)
	/// TLS on each entry's own port and transport.
	case host
}

public nonisolated struct STSPolicy: Sendable, Equatable {
	public let scope: STSPolicyScope
	let expiresAt: Date
	let preload: Bool

	public init(scope: STSPolicyScope, expiresAt: Date, preload: Bool) {
		if case let .port(port) = scope {
			precondition(port > 0)
		}

		self.scope = scope
		self.expiresAt = expiresAt
		self.preload = preload
	}

	init(port: UInt16, expiresAt: Date, preload: Bool) {
		self.init(scope: .port(port), expiresAt: expiresAt, preload: preload)
	}

	public var isExpired: Bool {
		expiresAt.timeIntervalSinceNow <= 0
	}
}

/** The stored form: `expiresAt` in seconds since 1970, `preload`, and either
 `port` or a `scope` of `"host"`.

 An entry without a `scope` pins its `port`. A host-only policy writes no
 `port`, so that a reader that knows only ports drops the entry instead of
 pinning the host to a WebSocket port. */
nonisolated extension STSPolicy: Codable {
	private enum CodingKeys: String, CodingKey {
		case port, expiresAt, preload, scope
	}

	private static let hostScope = "host"

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let scope: STSPolicyScope

		if try container.decodeIfPresent(String.self, forKey: .scope) == Self.hostScope {
			scope = .host
		} else {
			let port = try container.decode(UInt16.self, forKey: .port)

			guard port > 0 else {
				throw DecodingError.dataCorruptedError(forKey: .port, in: container, debugDescription: "Port 0 names no port")
			}

			scope = .port(port)
		}

		try self.init(
			scope: scope,
			expiresAt: Date(timeIntervalSince1970: container.decode(Double.self, forKey: .expiresAt)),
			preload: container.decodeIfPresent(Bool.self, forKey: .preload) ?? false
		)
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)

		try container.encode(expiresAt.timeIntervalSince1970, forKey: .expiresAt)
		try container.encode(preload, forKey: .preload)

		switch scope {
		case let .port(port): try container.encode(port, forKey: .port)
		case .host: try container.encode(Self.hostScope, forKey: .scope)
		}
	}
}
