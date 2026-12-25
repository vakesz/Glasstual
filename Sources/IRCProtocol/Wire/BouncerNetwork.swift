// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** One upstream network a soju account owns, as `BOUNCER NETWORK` describes it.

 The grammar is soju's `soju.im/bouncer-networks` extension. A network is
 named by an opaque identifier the bouncer assigns and described by a set of
 attributes. Only the attributes Glasstual shows or edits are kept; the rest are
 ignored so a bouncer that adds one does not break the listing. */
public nonisolated struct BouncerNetwork: Sendable, Equatable, Identifiable {
	/// What the bouncer says the upstream connection is doing.
	public enum State: String, Sendable, Equatable {
		case connected
		case connecting
		case disconnected
	}

	public let id: String
	public var name: String?
	public var state: State?
	/// The reason the upstream connection last failed, in the bouncer's words.
	public var error: String?
	public var host: String?
	public var port: UInt16?
	public var usesTLS: Bool?
	public var nickname: String?
	public var username: String?
	public var realName: String?

	/// The name the sidebar shows: the one the user chose, or the best
	/// stand-in the bouncer gave.
	public var displayName: String {
		name?.nonEmpty ?? host?.nonEmpty ?? id
	}

	/// A network from the identifier and attributes of one `BOUNCER NETWORK`
	/// line, or `nil` when either breaks the extension's grammar or its limits.
	public init?(id: String, attributeText: String) {
		guard BouncerNetworkAttributes.isValidNetworkIdentifier(id),
		      let attributes = BouncerNetworkAttributes.parse(attributeText)
		else { return nil }

		self.id = id
		apply(attributes)
	}

	/** Lays the attributes of an update over this network.

	 An update names only what changed. An attribute present with a value
	 replaces it, one present with an empty value is removed, and one that is
	 absent is left alone. */
	public mutating func apply(_ attributes: [String: String]) {
		for (key, value) in attributes {
			let text = value.nonEmpty
			switch key {
			case "name": name = text
			case "state": state = text.flatMap(State.init(rawValue:))
			case "error": error = text
			case "host": host = text
			case "port": port = text.flatMap(UInt16.init)
			case "tls": usesTLS = text.map { $0 == "1" }
			case "nickname": nickname = text
			case "username": username = text
			case "realname": realName = text
			default: break
			}
		}
	}

	public init(id: String, name: String? = nil, state: State? = nil) {
		self.id = id
		self.name = name
		self.state = state
	}
}

/** What a user asks the bouncer to store for a network.

 Fields left `nil` are not sent, so `CHANGENETWORK` leaves them alone. */
public nonisolated struct BouncerNetworkEdit: Sendable, Equatable {
	public var name: String?
	public var host: String?
	public var port: UInt16?
	public var usesTLS: Bool?
	public var nickname: String?
	public var username: String?
	public var realName: String?
	public var password: String?

	public nonisolated init(
		name: String? = nil,
		host: String? = nil,
		port: UInt16? = nil,
		usesTLS: Bool? = nil,
		nickname: String? = nil,
		username: String? = nil,
		realName: String? = nil,
		password: String? = nil
	) {
		self.name = name
		self.host = host
		self.port = port
		self.usesTLS = usesTLS
		self.nickname = nickname
		self.username = username
		self.realName = realName
		self.password = password
	}

	/// The attribute list for `ADDNETWORK` or `CHANGENETWORK`, in a stable order.
	public var attributeText: String {
		var pairs: [(String, String)] = []
		if let name {
			pairs.append(("name", name))
		}
		if let host {
			pairs.append(("host", host))
		}
		if let port {
			pairs.append(("port", String(port)))
		}
		if let usesTLS {
			pairs.append(("tls", usesTLS ? "1" : "0"))
		}
		if let nickname {
			pairs.append(("nickname", nickname))
		}
		if let username {
			pairs.append(("username", username))
		}
		if let realName {
			pairs.append(("realname", realName))
		}
		if let password {
			pairs.append(("pass", password))
		}
		return BouncerNetworkAttributes.serialize(pairs)
	}
}
