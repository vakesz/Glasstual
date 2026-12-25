// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The changes a plan makes that its preview has to spell out.
nonisolated extension SettingsTransferPlan {
	/** What the preview says about the endpoint and certificate checking of one
	 imported session. `reidentifiedAs` is the mode when the session became a new
	 network, and nil when it did not. */
	static func endpointRisks(
		existing: ServerConfig?, imported: ServerConfig, reidentifiedAs mode: SettingsTransferMode?
	) -> [SettingsRiskyChange] {
		var risks: [SettingsRiskyChange] = []
		var shown: SettingsRiskyChange.Endpoint?
		let outcome: SettingsRiskyChange.EndpointOutcome = switch mode {
		case .merge?: .newServerExistingKept
		case .restore?: .newServerExistingRemoved
		case nil: .sameServer
		}
		if let existing, let first = imported.serverList.first,
		   let from = existing.serverList.first.map(SettingsCredentialDestinations.endpoint),
		   case let to = SettingsCredentialDestinations.endpoint(of: first),
		   from.host.caseInsensitiveCompare(to.host) != .orderedSame || from.port != to.port
		   || from.isEncrypted != to.isEncrypted || from.webSocketURL != to.webSocketURL
		{
			risks.append(.serverEndpoint(server: imported.connectionName, from: from, to: to, outcome: outcome))
			shown = to
		}
		/* The line above already names the first server's new address; every
		 other place the file adds gets a line of its own. */
		if let existing, let mode {
			for destination in SettingsCredentialDestinations.added(by: imported, to: existing)
				where destination != shown.map(SettingsRiskyChange.Destination.server)
			{
				risks.append(.newDestination(server: imported.connectionName, destination: destination, mode: mode))
			}
		}
		if let existing {
			for (server, previous) in SettingsCredentialDestinations.decrypted(by: imported, from: existing)
				where SettingsCredentialDestinations.endpoint(of: server) != shown
			{
				risks.append(.serverEndpoint(
					server: imported.connectionName,
					from: SettingsCredentialDestinations.endpoint(of: previous),
					to: SettingsCredentialDestinations.endpoint(of: server),
					outcome: outcome
				))
			}
			if let route = SettingsCredentialDestinations.abandonedRoute(from: existing, to: imported) {
				risks.append(.routeAbandoned(server: imported.connectionName, route: route))
			}
		}
		if imported.validateServerCertificateChain == false,
		   existing?.validateServerCertificateChain ?? true
		{
			risks.append(.certificateValidationDisabled(server: imported.connectionName))
		}
		return risks
	}

	/** Everything the plan changes that the preview has to show in full.

	 A count tells the reader nothing about a rule that answers every message
	 with `/msg`, a scheme that makes `file:` text clickable, or a command a
	 server runs on connect, so each is reported with its content. */
	static func riskyChanges(
		from current: SettingsArchive, to result: SettingsArchive
	) -> [SettingsRiskyChange] {
		var changes = ruleRisks(from: current, to: result)

		func schemes(in archive: SettingsArchive) -> Set<String> {
			let keys = [SettingsKeys.LinkSchemes.permittedDefault, SettingsKeys.LinkSchemes.permitted]
			return Set(keys.flatMap { archive.effectiveValue(of: $0)?.stringArray ?? [] })
		}
		let addedSchemes = schemes(in: result).subtracting(schemes(in: current))
		if addedSchemes.isEmpty == false {
			changes.append(.linkSchemes(addedSchemes.sorted()))
		}

		for key in SettingsKeys.allKeys {
			if let risk = key.importRisk,
			   risk.isIntroduced(from: current.effectiveValue(of: key), to: result.effectiveValue(of: key))
			{
				changes.append(.setting(name: key.name))
			}
		}

		let versionReply = SettingsKeys.Identity.ctcpVersionMasquerade.name
		if let reply = result.values[versionReply]?.string, reply.isEmpty == false,
		   current.values[versionReply]?.string != reply
		{
			changes.append(.ctcpVersionReply(reply))
		}

		for session in result.sessions ?? [] where session.loginCommands.isEmpty == false {
			let existing = current.sessions?.first { $0.uniqueIdentifier == session.uniqueIdentifier }
			if existing?.loginCommands != session.loginCommands {
				changes.append(.connectCommands(server: session.connectionName, commands: session.loginCommands))
			}
		}

		return changes
	}

	/// What the rules the file adds or changes would do that this Mac's do not.
	private static func ruleRisks(from current: SettingsArchive, to result: SettingsArchive) -> [SettingsRiskyChange] {
		let name = SettingsKeys.Rules.messageRules.name
		let currentRules = SettingsValueRepair.messageRules(in: current.values[name])
		var changes: [SettingsRiskyChange] = []

		for (identifier, rule) in SettingsValueRepair.messageRules(in: result.values[name]).sorted(by: { $0.key < $1.key }) {
			let existing = currentRules[identifier]
			// An unchanged action does more once the rule answers other messages.
			let answersSameMessages = existing?.answersSameMessages(as: rule) == true
			if rule.action.isEmpty == false, existing?.action != rule.action || answersSameMessages == false {
				changes.append(.messageRuleAction(title: rule.title, action: rule.action))
			}
			if rule.ignoresContent, existing?.ignoresContent != true || answersSameMessages == false {
				changes.append(.messageRuleHides(title: rule.title))
			}
			if rule.forwardDestination.isEmpty == false,
			   existing?.forwardDestination != rule.forwardDestination || answersSameMessages == false
			{
				changes.append(.messageRuleForwards(title: rule.title, destination: rule.forwardDestination))
			}
		}

		return changes
	}
}

nonisolated extension SettingsArchive {
	/// What a read of the key gives once the archive is stored: a key it leaves
	/// out reads as its registered default.
	func effectiveValue(of key: any AnySettingsKey) -> PropertyListValue? {
		values[key.name] ?? key.registeredDefault
	}
}

private nonisolated extension MessageRule {
	/// Whether both rules answer the same text, senders, events and conversations.
	func answersSameMessages(as other: MessageRule) -> Bool {
		match == other.match && events == other.events && additionalCommands == other.additionalCommands
			&& answersSameSenders(as: other) && answersSameConversations(as: other)
	}

	private func answersSameSenders(as other: MessageRule) -> Bool {
		senderMatch == other.senderMatch && isLimitedToMyself == other.isLimitedToMyself
			&& ignoresOperators == other.ignoresOperators
			&& ageComparator == other.ageComparator && ageLimit == other.ageLimit
	}

	private func answersSameConversations(as other: MessageRule) -> Bool {
		destination == other.destination
			&& Set(limitedChannelIDs) == Set(other.limitedChannelIDs)
			&& Set(limitedSessionIDs) == Set(other.limitedSessionIDs)
	}
}
