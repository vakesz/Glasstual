// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

struct SessionCapabilitiesDidChange: SubjectMessage {
	typealias Subject = ServerSession

	nonisolated static let name = Notification.Name("Glasstual.sessionCapabilitiesDidChange")

	let subject: ServerSession
}

/// What the negotiated capabilities let the session do, read by everything past
/// registration. The negotiation that produces these answers lives in
/// ``CapabilityNegotiationState``.
extension ServerSession {
	func isCapabilityEnabled(_ capability: CapabilitySet) -> Bool {
		capabilities.contains(capability)
	}

	func isCapabilitySupported(_ capability: String) -> Bool {
		CapabilityRegistry.defaultRegistry.isCapabilitySupported(capability, settings: environment.settings)
	}

	var enabledCapabilitiesStringValue: String {
		capabilityNegotiation.enabledCapabilitiesStringValue
	}

	/// Whether the server tracks presence for the session, through `MONITOR`
	/// or `WATCH`.
	var supportsAdvancedTracking: Bool {
		isCapabilityEnabled(.monitorCommand) || isCapabilityEnabled(.watchCommand)
	}

	/// Whether member away state is kept current, by `away-notify` or by the
	/// user's own polling setting.
	var monitorAwayStatus: Bool {
		isCapabilityEnabled(.awayNotify) || environment.settings.trackUserAwayStatusMaximumChannelSize > 0
	}
}

extension ServerSession {
	func enableCapability(_ capability: CapabilitySet) {
		let couldTrackPresence = supportsAdvancedTracking
		capabilityNegotiation.enable(capability)
		/* ISUPPORT usually lands after login has already marked every direct
		 conversation active. The moment the server offers MONITOR or WATCH, ask
		 about the peers; it answers at once with who is really there, well
		 before the tracked-user list is built ten seconds in. An ISUPPORT before
		 registration leaves that to 001, which asks once it is registered. */
		if couldTrackPresence == false, supportsAdvancedTracking, isLoggedIn {
			modifyWatchList(byAdding: true, nicknames: directPeerNicknames)
		}
	}

	func disableCapability(_ capability: CapabilitySet) {
		capabilityNegotiation.disable(capability)
	}

	/** Capability bits that did not come from `CAP`.

	 ISUPPORT stands in for a handful of capabilities on servers that never
	 offered them, and SASL records its result the same way. They are kept
	 apart from the acknowledged names so that withdrawing one never withdraws
	 the other. */
	var capabilityFacts: CapabilitySet {
		capabilityNegotiation.facts
	}

	func addCapabilityFacts(_ capability: CapabilitySet) {
		capabilityNegotiation.addFacts(capability)
	}

	func removeCapabilityFacts(_ capability: CapabilitySet) {
		capabilityNegotiation.removeFacts(capability)
	}

	/** Applies what an ISUPPORT line asked for.

	 ``ISupport`` only reads tokens, so this is the one place a token reaches
	 the capability state or the wire. A legacy `PROTOCTL` line goes out once:
	 the fact the session records is what stops the next 005 repeating it. */
	func apply(_ effects: ISupportEffects) {
		if effects.withdrawnCapabilities.isEmpty == false {
			removeCapabilityFacts(effects.withdrawnCapabilities)
		}

		for legacy in effects.legacyCapabilities where capabilityFacts.contains(legacy.capability) == false {
			guard isLoggedIn else {
				if capabilityNegotiation.deferredLegacyCapabilities.contains(legacy) == false {
					capabilityNegotiation.deferredLegacyCapabilities.append(legacy)
				}
				continue
			}
			sendLine(legacy.command)
			addCapabilityFacts(legacy.capability)
		}

		if effects.enabledCapabilities.isEmpty == false {
			enableCapability(effects.enabledCapabilities)
		}
	}

	/// Sends what an ISUPPORT before registration had to hold back: the legacy
	/// `PROTOCTL` lines and the presence watch list.
	func flushPreRegistrationISupportEffects() {
		let deferred = capabilityNegotiation.deferredLegacyCapabilities
		capabilityNegotiation.deferredLegacyCapabilities.removeAll()
		apply(ISupportEffects(legacyCapabilities: deferred))
		if supportsAdvancedTracking {
			modifyWatchList(byAdding: true, nicknames: directPeerNicknames)
		}
	}
}
