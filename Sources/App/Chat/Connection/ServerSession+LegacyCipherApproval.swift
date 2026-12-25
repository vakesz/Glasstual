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
	 session does nothing until the user answers. Connecting remembers the
	 approval and dials the same endpoint again. */
	func askToAllowLegacyCipherSuites(after refusal: LegacyCipherRefusal) {
		let endpoint = refusal.endpoint
		requestAnswer(
			Self.legacyCipherAlert(host: endpoint.host),
			boundToConnection: false,
			isCurrent: { $0.connectionState.canConnect },
			unattended: .default,
			revealsMainWindow: false,
			answer: { session, answer in
				guard answer.response == .alternate else { return }
				session.environment.services.serverApprovals.allowLegacyCipherSuites(
					forHost: endpoint.host, port: endpoint.port
				)
				session.endpoints.pending = endpoint
				session.connect(bypassProxy: refusal.bypassedProxy)
			}
		)
	}

	/// "Don't Connect" is the default and the Escape button. The wording claims
	/// nothing about the server: someone on the network can force the same failure.
	static func legacyCipherAlert(host: String) -> AlertRequest {
		AlertRequest(
			title: String(localized: .ServerApprovals.legacyCipherTitle(host)),
			body: String(localized: .ServerApprovals.legacyCipherBody),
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
