// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension CapabilityRegistry {
	static let defaultRegistry = CapabilityRegistry(capabilities: defaultCapabilities)

	/// The IRCv3 extension page a standard capability is defined by.
	private static func ircv3Specification(_ slug: String) -> URL? {
		URL(string: "https://ircv3.net/specs/extensions/\(slug)")
	}

	/// The ZNC documentation page a bouncer capability is described by.
	private static func zncSpecification(_ page: String) -> URL? {
		URL(string: "https://wiki.znc.in/\(page)")
	}

	/// The soju documentation page a bouncer capability is described by.
	private static func sojuSpecification(_ page: String) -> URL? {
		URL(string: "https://git.sr.ht/~emersion/soju/tree/master/item/doc/ext/\(page).md")
	}

	private static var defaultCapabilities: [Capability] {
		let saslGeneric = CapabilitySet.saslGeneric
		let zncPlaybackModule = CapabilitySet.zncPlaybackModule
		let zncServerTime = CapabilitySet.zncServerTime
		let zncServerTimeISO = CapabilitySet.zncServerTimeISO
		/* ZNC documents its own capabilities on one page rather than one page
		 each, so the three that have no page of their own share it. */
		let zncCapabilities = zncSpecification("Developer:Cap")

		return [
			Capability.capability(
				named: "account-notify",
				identifier: .accountNotify,
				specification: ircv3Specification("account-notify")
			),
			Capability.capability(
				named: "account-tag",
				identifier: .accountTag,
				specification: ircv3Specification("account-tag")
			),
			Capability.capability(
				named: "cap-notify",
				identifier: .capNotify,
				specification: ircv3Specification("capability-negotiation")
			),
			Capability.capability(
				named: "message-tags",
				identifier: .messageTags,
				specification: ircv3Specification("message-tags")
			),
			Capability.capability(
				named: "away-notify",
				identifier: .awayNotify,
				specification: ircv3Specification("away-notify")
			),
			Capability.capability(
				named: "batch",
				identifier: .batch,
				specification: ircv3Specification("batch")
			),
			Capability.capability(
				named: "chghost",
				identifier: .changeHost,
				specification: ircv3Specification("chghost")
			),
			/* `REGISTER` and `VERIFY` need the capability enabled; the unprefixed
				name is never requested while the specification is a draft. */
			Capability.capability(
				named: AccountRegistrationCapabilityValues.capabilityName,
				identifier: .accountRegistration,
				specification: ircv3Specification("account-registration")
			),
			Capability.capability(
				named: "draft/channel-rename",
				identifier: .channelRename,
				specification: ircv3Specification("channel-rename")
			),
			Capability(
				name: "draft/chathistory",
				identifier: .chatHistory,
				requestedByDefault: true,
				gate: .chatHistory,
				dependencies: ["batch", "server-time", "message-tags"],
				negotiation: .automatic,
				specification: ircv3Specification("chathistory")
			),

			/* Only history pages change with this, so it goes with the
				capability that asks for them. */
			Capability(
				name: "draft/event-playback",
				identifier: .eventPlayback,
				requestedByDefault: true,
				dependencies: ["draft/chathistory"],
				specification: ircv3Specification("chathistory")
			),

			/* The answers to metadata queries arrive in batches, which the
				specification requires to be negotiated. `metadata-notify` is
				never requested beside it. */
			Capability(
				name: MetadataCapabilityValues.capabilityName,
				identifier: .metadata,
				requestedByDefault: true,
				dependencies: ["batch"],
				specification: ircv3Specification("metadata")
			),

			Capability(
				name: "draft/message-redaction",
				identifier: .messageRedaction,
				requestedByDefault: true,
				dependencies: ["message-tags"],
				specification: ircv3Specification("message-redaction")
			),

			Capability(
				name: "draft/read-marker",
				identifier: .readMarker,
				requestedByDefault: true,
				gate: .readMarker,
				specification: ircv3Specification("read-marker")
			),

			Capability(
				name: "echo-message",
				identifier: .echoMessage,
				requestedByDefault: true,
				gate: .echoMessage,
				specification: ircv3Specification("echo-message")
			),
			/* Only the draft name: software that implements the draft must not
				use the unprefixed one. Batching is optional, so it depends on nothing. */
			Capability.capability(
				named: "draft/extended-isupport",
				identifier: .extendedISupport,
				specification: ircv3Specification("extended-isupport")
			),
			Capability.capability(
				named: "extended-join",
				identifier: .extendedJoin,
				specification: ircv3Specification("extended-join")
			),
			Capability.capability(
				named: "extended-monitor",
				identifier: .extendedMonitor,
				specification: ircv3Specification("extended-monitor")
			),
			Capability.capability(
				named: "invite-notify",
				identifier: .inviteNotify,
				specification: ircv3Specification("invite-notify")
			),
			Capability(
				name: "labeled-response",
				identifier: .labeledResponse,
				requestedByDefault: true,
				dependencies: ["batch"],
				negotiation: .automatic,
				specification: ircv3Specification("labeled-response")
			),
			Capability(
				name: MultilineLimits.capabilityName,
				identifier: .multiline,
				requestedByDefault: true,
				dependencies: ["batch", "message-tags"],
				specification: ircv3Specification("multiline")
			),
			Capability.capability(
				named: "multi-prefix",
				identifier: .multiPrefix,
				specification: ircv3Specification("multi-prefix")
			),
			Capability.capability(
				named: "draft/no-implicit-names",
				identifier: .noImplicitNames,
				specification: ircv3Specification("no-implicit-names")
			),
			Capability.capability(
				named: "no-implicit-names",
				identifier: .noImplicitNames,
				aliasOf: "draft/no-implicit-names",
				specification: ircv3Specification("no-implicit-names")
			),
			/* The specification is still a draft, so servers advertise
				`draft/pre-away`. The unprefixed name is the ratified one and is
				accepted too; only one of the two is ever requested. */
			Capability.capability(
				named: "draft/pre-away",
				identifier: .preAway,
				specification: ircv3Specification("pre-away")
			),
			Capability.capability(
				named: "pre-away",
				identifier: .preAway,
				aliasOf: "draft/pre-away",
				specification: ircv3Specification("pre-away")
			),
			Capability(
				name: "sasl",
				identifier: saslGeneric,
				requestedByDefault: true,
				negotiation: .sasl,
				specification: ircv3Specification("sasl-3.1")
			),
			Capability.capability(
				named: "server-time",
				identifier: .serverTime,
				specification: ircv3Specification("server-time")
			),
			Capability.capability(
				named: "setname",
				identifier: .setName,
				specification: ircv3Specification("setname")
			),
			/* The listing arrives in a `BATCH`, so both depend on it. Notifications
				build on the listing. A bound connection is never offered either. */
			Capability(
				name: "soju.im/bouncer-networks",
				identifier: .bouncerNetworks,
				requestedByDefault: true,
				dependencies: ["batch"],
				specification: sojuSpecification("bouncer-networks")
			),
			Capability(
				name: "soju.im/bouncer-networks-notify",
				identifier: .bouncerNetworksNotify,
				requestedByDefault: true,
				dependencies: ["soju.im/bouncer-networks"],
				specification: sojuSpecification("bouncer-networks-notify")
			),
			Capability.capability(
				named: "standard-replies",
				identifier: .standardReplies,
				specification: ircv3Specification("standard-replies")
			),
			Capability.capability(
				named: "userhost-in-names",
				identifier: .userhostInNames,
				specification: ircv3Specification("userhost-in-names")
			),
			Capability(
				name: "znc.in/playback",
				identifier: CapabilitySet(
					rawValue: CapabilitySet.playback.rawValue | zncPlaybackModule.rawValue
				),
				requestedByDefault: true,
				gate: .always,
				specification: zncSpecification("Playback")
			),
			Capability.capability(
				named: "znc.in/self-message",
				identifier: .zncSelfMessage,
				specification: zncSpecification("Query_buffers")
			),
			Capability(
				name: "znc.in/server-time",
				identifier: CapabilitySet(
					rawValue: CapabilitySet.serverTime.rawValue | zncServerTime.rawValue
				),
				requestedByDefault: true,
				gate: .always,
				specification: zncCapabilities
			),
			Capability(
				name: "znc.in/server-time-iso",
				identifier: CapabilitySet(
					rawValue: CapabilitySet.serverTime.rawValue | zncServerTimeISO.rawValue
				),
				requestedByDefault: true,
				gate: .always,
				specification: zncCapabilities
			),
			Capability.capability(
				named: "znc.in/tlsinfo",
				identifier: .zncCertInfoModule,
				specification: zncCapabilities
			),
		]
	}
}
