// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The endpoint of an attempt that ended because the server took none of the
 modern cipher suites, and the user has not allowed the older ones.

 Nothing was registered over that attempt, so no credential was sent and no
 server is waiting while the user decides. */
struct LegacyCipherRefusal {
	let endpoint: PendingIRCEndpoint
	/// Whether the attempt went around the network's proxy at the user's request.
	let bypassedProxy: Bool

	/// Nil when `error` is not that refusal.
	init?(_ error: Error?, socketConfig: ConnectionConfig?, sessionConfig: ServerConfig) {
		guard let error = error as NSError?, let socketConfig,
		      error.domain == connectionErrorDomain,
		      error.code == Int(ConnectionErrorCode.legacyCipherSuitesRequired.rawValue)
		else { return nil }
		var transport = ServerTransport.irc
		var webSocketPath = "/"
		if case let .webSocket(options) = socketConfig.transport {
			transport = .webSocket
			webSocketPath = options.path
		}
		endpoint = PendingIRCEndpoint(
			host: socketConfig.serverAddress,
			port: socketConfig.serverPort,
			secured: true,
			origin: nil,
			reason: .userCommand,
			transport: transport,
			webSocketPath: webSocketPath
		)
		bypassedProxy = socketConfig.proxyType == .none && sessionConfig.proxyType != .none
	}
}

extension ServerSession {
	/** Asks whether to connect with cipher suites that are not forward secret.

	 Asked once the connection is torn down, with no reconnect scheduled, so the
	 session does nothing until the user answers. Connecting dials the same
	 endpoint again with the older suites allowed. The approval is remembered
	 only for a server in the network's list, where the user can take it back;
	 for any other it ends with that attempt. */
	func askToAllowLegacyCipherSuites(after refusal: LegacyCipherRefusal) {
		let endpoint = refusal.endpoint
		let remembers = isListed(endpoint)
		requestAnswer(
			Self.legacyCipherAlert(host: endpoint.host, remembers: remembers),
			boundToConnection: false,
			isCurrent: { $0.connectionState.canConnect },
			unattended: .default,
			revealsMainWindow: false,
			answer: { session, answer in
				guard answer.response == .alternate else { return }
				/* The list can have lost the server while the question was open. */
				if remembers, session.isListed(endpoint) {
					session.environment.services.serverApprovals.allowLegacyCipherSuites(
						forHost: endpoint.host, port: endpoint.port
					)
				}
				session.endpoints.pending = endpoint
				session.connect(bypassProxy: refusal.bypassedProxy, allowsLegacyCipherSuites: true)
			}
		)
	}

	private func isListed(_ endpoint: PendingIRCEndpoint) -> Bool {
		listsServer(host: endpoint.host, port: endpoint.port)
	}

	/** Whether the server list has an entry for `host` on `port`.

	 Server Properties lists approvals by those entries, so an approval for any
	 other address, another port of a listed host included, could not be taken
	 back. It also decides whether an accepted certificate is remembered. */
	func listsServer(host: String, port: UInt16) -> Bool {
		let key = ServerApprovalStore.key(forHost: host, port: port)
		return config.serverList.contains {
			ServerApprovalStore.key(forHost: $0.serverAddress, port: $0.serverPort) == key
		}
	}

	/// "Don't Connect" is the default and the Escape button. The wording claims
	/// nothing about the server: someone on the network can force the same
	/// failure. It ends in what connecting stores.
	static func legacyCipherAlert(host: String, remembers: Bool) -> AlertRequest {
		let consequence = remembers
			? String(localized: .ServerApprovals.legacyCipherIsRemembered)
			: String(localized: .ServerApprovals.legacyCipherAppliesOnce)
		return AlertRequest(
			title: String(localized: .ServerApprovals.legacyCipherTitle(host)),
			body: String(localized: .ServerApprovals.legacyCipherBody) + "\n\n" + consequence,
			defaultButton: String(localized: .ServerApprovals.legacyCipherDontConnect),
			alternateButton: String(localized: .ServerApprovals.legacyCipherConnect),
			destructiveButton: .alternate,
			cancelButton: .default,
			style: .warning,
			sensitivity: .security,
			keywords: [.default: .cancel, .alternate: .connect],
			accessibilityIdentifier: AccessibilityIdentifier.legacyCipherApproval
		)
	}
}
