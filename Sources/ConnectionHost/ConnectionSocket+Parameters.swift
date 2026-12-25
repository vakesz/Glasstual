// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network

// MARK: - Parameters

extension ConnectionSocket {
	/** The proxy this connection goes through, or nil when it dials the server
	 itself.

	 Tor listens on 9150 when Tor Browser runs it and on 9050 as a service of its
	 own. Which one is there is settled before the dial, and when neither is the
	 connection fails: it never goes around a proxy the user asked for. */
	func chooseProxy() async throws -> ProxyEndpoint? {
		switch config.proxyType {
		case .none, .automatic:
			return nil
		case .socks5, .HTTP:
			guard let host = config.proxyAddress, host.isEmpty == false else {
				throw ConnectionError.other(message: String(localized: .ConnectionErrors.proxyAddressMissing))
			}

			return ProxyEndpoint(host: host, port: config.proxyPort)
		case .tor:
			let port = await LoopbackPortProbe.firstAcceptingPort(among: ProxyEndpoint.torPorts)
			try Task.checkCancellation()

			guard let port else {
				throw ConnectionError.other(message: String(localized: .ConnectionErrors.torNotRunning))
			}

			return ProxyEndpoint(host: ProxyEndpoint.torAddress, port: port)
		}
	}

	func applyProxy(to parameters: NWParameters) {
		ConnectionParameters.applyProxy(
			config, through: dial.proxy, to: parameters, uniqueIdentifier: uniqueIdentifier
		)
	}

	/** The configured handshake, with the one thing the configuration cannot
	 answer: whether this peer's certificate chain is acceptable.

	 The validator is the same on both dials. A downgrade to the legacy suites
	 changes what is negotiated and nothing about who the peer has to be. */
	func constructedTLS() throws -> TLS {
		let generation = dial.generation

		return try ConnectionParameters.tls(
			for: config,
			offeringLegacyCipherSuites: dial.offersLegacyCipherSuites
		).certificateValidator { [weak self] _, trust in
			guard let self else { return false }

			let diagnostics = config.diagnostics
			diagnostics?.record(.certificateEvaluationStarted)
			/* sec_trust_copy_ref() follows the Create Rule; the result is +1.
			 The evaluation runs here, outside the actor, and only its values
			 are handed on. */
			let evaluation = ServerTrustEvaluation.evaluate(
				sec_trust_copy_ref(trust).takeRetainedValue(),
				serverAddress: config.serverAddress
			)
			diagnostics?.record(.certificateEvaluationCompleted)

			return await validateCertificate(evaluation, generation: generation)
		}
	}
}
