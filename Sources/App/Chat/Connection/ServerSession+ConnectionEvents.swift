// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import ConnectionCore
import Foundation

/// How the console reports the TLS version and cipher a connection settled on.
/// A legacy suite says so: it still connects, and the user should know.
func cipherSuiteText(protocolName: String, cipherName: String, legacy: Bool) -> String {
	if legacy {
		return String(localized: .IRC.withTheCipherSuite4Deprecated(protocolName, cipherName))
	}

	return String(localized: .IRC.withTheCipherSuite(protocolName, cipherName))
}

/// What the session does with what its socket reports.
extension ServerSession {
	func connectionWillConnect(toProxy proxyHost: String, port proxyPort: UInt16) {
		switch socket?.config.proxyType {
		case .socks5, .tor:
			printDebugInformation(toConsole: String(localized: .IRC.connectingUsingSocks5ProxyOnPort(proxyHost, String(proxyPort))))
		case .HTTP:
			printDebugInformation(toConsole: String(localized: .IRC.connectingUsingHttpProxyOnPort(proxyHost, String(proxyPort))))
		default:
			break
		}
	}

	func connectionDidSecure(protocolType: tls_protocol_version_t, cipherSuite: tls_ciphersuite_t) {
		if let attempt = sts.noteSecured() {
			environment.services.stsPolicies.noteUpgradeSucceeded(host: attempt.host)
		}
		output?.sidebarNeedsRefresh()
		output?.updateTitle(for: self)
		let isLegacy = SecureTransportSupport.isCipherSuiteLegacy(cipherSuite)
		let description = cipherSuiteText(
			protocolName: SecureTransportSupport.description(forProtocolType: protocolType),
			cipherName: SecureTransportSupport.description(forCipherSuite: cipherSuite),
			legacy: isLegacy
		)
		printDebugInformation(toConsole: String(localized: .IRC.connectionSecuredUsing(description)))

		/* Said on every connection that settled on a suite without forward
		 secrecy. Keyed on what was negotiated rather than on what the user
		 allowed, so no path that reaches such a suite can miss the warning. */
		if isLegacy {
			printDebugInformation(toConsole: String(localized: .IRC.connectionIsNotForwardSecret))
		}

		if registration.gate == .awaitingTLS {
			beginRegistration()
		}
	}

	func connectionDidConnect() {
		guard canContinueConnecting else {
			cancelReconnect()
			disconnect()
			return
		}

		startRetryTimer()
		if let connectedAddress = socket?.connectedAddress, socket?.config.serverAddress.isIPAddress == false {
			printDebugInformation(toConsole: String(localized: .IRC.connectionToHostAtEstablished(connectedAddress)))
		} else {
			printDebugInformation(toConsole: String(localized: .IRC.connectionToHostEstablished))
		}

		connectionState.didConnect()
		userNickname = config.nickname
		registration.nicknameRetry.sentNickname = config.nickname
		output?.updateTitle(for: self)
		ServerSessionDidConnect(subject: self).post()

		/* A connection that is to be TLS registers once the handshake says
		 what stands behind the certificate: `PASS` waits on that, and the
		 lines after it wait on `PASS`. */
		if socket?.config.connectionPrefersSecuredConnection == true, isSecured == false {
			registration.gate = .awaitingTLS
			return
		}
		beginRegistration()
	}

	func connectionDidDisconnect(error disconnectError: Error?) {
		if let attempt = sts.noteDisconnect(withError: disconnectError != nil) {
			environment.services.stsPolicies.noteUpgradeFailed(host: attempt.host, port: attempt.port)
		}
		let legacyCipherRefusal = LegacyCipherRefusal(disconnectError, socketConfig: socket?.config, sessionConfig: config)
		if legacyCipherRefusal != nil {
			/* Reconnecting would fail the same way until the user decides. */
			cancelReconnect()
		}
		changeStateOff(withError: disconnectError)
		invokeDisconnectCallbacks()
		ServerSessionDidDisconnect(subject: self).post()
		if let legacyCipherRefusal {
			askToAllowLegacyCipherSuites(after: legacyCipherRefusal)
		}
	}

	func connectionDidCloseReadStream() {
		guard !isTerminating, !isDisconnecting else { return }
		if isQuitting {
			disconnect()
			return
		}
		printDebugInformation(toConsole: String(localized: .IRC.serverClosedReadStream))
	}

	func connectionWillSend(_ data: String) {
		guard !isTerminating else { return }
		noteLabeledLineWritten(data)
		noteUnprintedLineWritten(data)
		rawDataLogOutgoingTraffic(data)
	}

	func presentCertificateTrustInformation() {
		guard isSecured else { return }
		socket?.showCertificateDetails()
	}
}
