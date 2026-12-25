// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	/** Applies an `sts` advertisement, reporting whether it abandoned the connection.

	 An upgrade closes the unencrypted socket and reconnects over TLS. Whatever
	 negotiation that socket still had to do is abandoned with it: a `CAP REQ`
	 or `CAP END` written after the upgrade was decided goes to a server the
	 session has just resolved not to talk to in clear. */
	func handleSTSCapability(from offered: [String: [String]]) -> Bool {
		guard let values = offered["sts"],
		      let parsed = STSCapabilityValues.values(fromCapabilityValues: values)
		else {
			return false
		}

		let host = socket?.config.serverAddress.nonEmpty ?? serverAddress?.nonEmpty

		guard let host else {
			return false
		}

		let connectedPort = socket?.config.serverPort ?? 0
		let connectedTransport = socket.map { ServerTransport($0.config.transport) } ?? .irc
		let action = environment.services.stsPolicies.applyCapabilityValues(
			parsed,
			forHost: host,
			connectedPort: connectedPort,
			transport: connectedTransport,
			secured: isSecured,
			certificateChainValidated: socket?.isSecuredWithValidatedCertificate ?? false
		)

		switch action {
		case let .upgrade(upgradePort):
			return beginSTSUpgrade(toHost: host, port: upgradePort)
		case let .upgradeWithheld(upgradePort):
			printDebugInformation(toConsole: String(
				localized: .TransportSecurity.encryptedConnectionUpgradeFailed(host, String(upgradePort))
			))
		case let .stored(scope):
			sts.activePolicy = STSConnectionPolicy(
				host: host, port: connectedPort, transport: connectedTransport, values: parsed
			)
			switch scope {
			case let .port(policyPort):
				printDebugInformation(toConsole: String(localized: .IRC.storedAStrictTransportSecurityPolicy(String(policyPort))))
			case .host:
				printDebugInformation(toConsole: String(localized: .IRC.storedAStrictTransportSecurityHostPolicy))
			}
		case .cleared:
			sts.activePolicy = nil
			printDebugInformation(toConsole: String(localized: .IRC.serverWithdrewItsStrictTransportSecurity))
		case .none:
			break
		}

		return false
	}

	/// Closes the unencrypted connection and opens `port` over TLS instead.
	/// False when this attempt has upgraded already, or there is no port.
	private func beginSTSUpgrade(toHost host: String, port: UInt16) -> Bool {
		// Snapshot the pending secret too: teardown may retire its keychain item.
		var origin = endpoints.current
		origin?.pendingServerPassword = PendingKeychainSecret(sessionServerPassword)
		let endpoint = PendingIRCEndpoint(
			host: host,
			port: port,
			secured: true,
			origin: origin,
			reason: .stsUpgrade
		)
		guard port > 0, sts.beginUpgrade(to: endpoint) else {
			return false
		}

		if case .webSocket = socket?.config.transport {
			printDebugInformation(toConsole: String(localized: .IRC.stsUpgradeChangesTransport(String(port))))
		} else {
			printDebugInformation(toConsole: String(localized: .IRC.serverOffersStrictTransportSecurityReconnecting(String(port))))
		}
		addDisconnectCallback { [weak self] in
			guard let self else { return }
			endpoints.pending = endpoint
			connect()
		}

		disconnect()

		return true
	}
}
