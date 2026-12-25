// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

public enum CapabilityGate: Sendable, Equatable {
	case always
	case echoMessage
	case chatHistory
	case readMarker
}

/// How a capability is negotiated: on its own, or through a SASL exchange.
public enum CapabilityNegotiationKind: Sendable, Equatable {
	case automatic
	case sasl
}

public struct Capability: Sendable {
	public let name: String
	public let identifier: CapabilitySet
	public let requestedByDefault: Bool
	public let gate: CapabilityGate
	public let dependencies: [String]
	public let negotiation: CapabilityNegotiationKind

	/** The name this one is the unprefixed spelling of, for a capability whose
	 ratified name drops the `draft/` prefix.

	 Both spellings stay in the catalog, because a server advertises whichever
	 one it implements, but they are one feature: the session asks for only one
	 of them, and a user's choice to switch the feature off covers both. */
	public let aliasOf: String?

	/** Where the capability is defined: an IRCv3 extension page, or the ZNC
	 documentation for a bouncer capability.

	 It is a protocol-level constant rather than something a view holds, so the
	 declaration that names a capability is also what says where it comes from.
	 A capability the session requests without a published document has none. */
	public let specification: URL?

	public static func capability(
		named name: String,
		identifier: CapabilitySet,
		requestedByDefault: Bool = true,
		aliasOf: String? = nil,
		specification: URL? = nil
	) -> Capability {
		Capability(
			name: name,
			identifier: identifier,
			requestedByDefault: requestedByDefault,
			gate: .always,
			dependencies: [],
			negotiation: .automatic,
			aliasOf: aliasOf,
			specification: specification
		)
	}

	public init(
		name: String,
		identifier: CapabilitySet,
		requestedByDefault: Bool,
		gate: CapabilityGate = .always,
		dependencies: [String] = [],
		negotiation: CapabilityNegotiationKind = .automatic,
		aliasOf: String? = nil,
		specification: URL? = nil
	) {
		precondition(name.isEmpty == false)

		/* IRCv3 capability names are case-sensitive, so the name is kept as
		 declared. Every name the registry declares is lower case, which is
		 what every network advertises. */
		self.name = name
		self.identifier = identifier
		self.requestedByDefault = requestedByDefault
		self.gate = gate
		self.dependencies = dependencies
		self.negotiation = negotiation
		self.aliasOf = aliasOf
		self.specification = specification
	}
}
