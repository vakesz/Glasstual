// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension SettingsRiskyChange {
	/// The line the import preview shows for this change, with the content the
	/// change would bring in.
	var previewDescription: String {
		switch self {
		case let .messageRuleAction(title, action):
			String(localized: .SettingsTransfer.riskyRuleAction(title, action))
		case let .messageRuleHides(title):
			String(localized: .SettingsTransfer.riskyRuleHidesMessages(title))
		case let .messageRuleForwards(title, destination):
			String(localized: .SettingsTransfer.riskyRuleForwardsMessages(title, destination))
		case let .linkSchemes(schemes):
			String(localized: .SettingsTransfer.riskyLinkSchemes(schemes.formatted(.list(type: .and))))
		case let .setting(name):
			SettingsKeys.key(named: name)?.importRisk.map { String(localized: $0.warning) } ?? name
		case let .ctcpVersionReply(reply):
			String(localized: .SettingsTransfer.riskyCtcpVersionReply(reply))
		case let .connectCommands(server, commands):
			String(localized: .SettingsTransfer.riskyConnectCommands(server, commands.joined(separator: "\n")))
		case let .serverEndpoint(server, from, to, outcome):
			switch outcome {
			case .sameServer:
				String(localized: .SettingsTransfer.riskyServerEndpointSameServer(
					server, from.previewDescription, to.previewDescription
				))
			case .newServerExistingKept:
				String(localized: .SettingsTransfer.riskyServerEndpointNewKept(
					server, from.previewDescription, to.previewDescription
				))
			case .newServerExistingRemoved:
				String(localized: .SettingsTransfer.riskyServerEndpointNewRemoved(
					server, from.previewDescription, to.previewDescription
				))
			}
		case let .certificateValidationDisabled(server):
			String(localized: .SettingsTransfer.riskyCertificateValidation(server))
		case let .newDestination(server, destination, mode):
			switch mode {
			case .merge:
				String(localized: .SettingsTransfer.riskyNewDestinationKept(server, destination.previewDescription))
			case .restore:
				String(localized: .SettingsTransfer.riskyNewDestinationRemoved(server, destination.previewDescription))
			}
		case let .routeAbandoned(server, .tor):
			String(localized: .SettingsTransfer.riskyTorAbandoned(server))
		case let .routeAbandoned(server, .proxy(host, port)):
			String(localized: .SettingsTransfer.riskyProxyAbandoned(server, host, String(port)))
		}
	}
}

private extension SettingsRiskyChange.Destination {
	var previewDescription: String {
		switch self {
		case let .server(endpoint):
			endpoint.previewDescription
		case let .proxy(host, port):
			String(localized: .SettingsTransfer.destinationProxy(host, String(port)))
		}
	}
}

private extension SettingsRiskyChange.Endpoint {
	var previewDescription: String {
		if let webSocketURL {
			return String(localized: .SettingsTransfer.websocketEndpoint(webSocketURL))
		}
		return isEncrypted
			? String(localized: .SettingsTransfer.endpointEncrypted(host, String(port)))
			: String(localized: .SettingsTransfer.endpointPlain(host, String(port)))
	}
}
