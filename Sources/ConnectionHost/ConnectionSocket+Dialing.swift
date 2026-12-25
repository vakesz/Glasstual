// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network
import os

extension ConnectionSocket {
	// MARK: - Connection task

	/** Dials, and dials once more without forward secrecy when the peer accepted
	 none of the suites the selection offered and the user has agreed to that.

	 The selected suites are offered first on every connect, so a server that has
	 since been fixed is reached the right way with no state to clear. The second
	 dial is part of the same connection attempt: it costs the application no
	 reconnect-backoff step, because as far as the application is concerned this
	 transport has not failed yet. */
	func runConnection() async {
		let failure = await runDial()

		guard failedForWantOfForwardSecrecy else {
			finish(with: failure)

			return
		}

		guard config.allowsLegacyCipherSuites else {
			finish(with: .legacyCipherSuitesRequired)

			return
		}

		let identifier = uniqueIdentifier

		ConnectionHostLog.connection.notice(
			"Connection \(identifier, privacy: .public) found no cipher suite in common; offering the legacy suites once"
		)

		dial = dial.retryOfferingLegacyCipherSuites()
		phase = .connecting
		config.diagnostics?.record(.transportStarted)
		scheduleConnectTimeout()

		/* The second dial can establish and then run for hours. Its eventual
		 failure belongs to that connection, and a certificate rejection during
		 its handshake must also retain its own classification. */
		await finish(with: runDial())
	}

	/** Runs the current dial, and returns the reason it ended — nil when it
	 ended with none.

	 Its own task, so that ending the dial — the owner's close, or this
	 transport's answer to a failure — cancels the dial without cancelling the
	 supervisor that may still have the legacy retry to run. */
	private func runDial() async -> ConnectionError? {
		let task = Task { [weak self] () -> ConnectionError? in
			guard let self else { return nil }

			return await performDial()
		}

		dialTask = task
		/* A close can land before the task that runs the dial has started. */
		if isOpen == false {
			task.cancel()
		}

		let failure = await task.value

		dialTask = nil

		return failure
	}

	private func performDial() async -> ConnectionError? {
		do {
			if dial.proxy == nil, let proxy = try await chooseProxy() {
				dial.proxy = proxy
				events.yield(.willConnectToProxy(host: proxy.host, port: proxy.port))
			}
			try Task.checkCancellation()

			let endpoint = NWEndpoint.hostPort(
				host: NWEndpoint.Host(config.serverAddress),
				port: NWEndpoint.Port(integerLiteral: config.serverPort)
			)
			if config.connectionPrefersSecuredConnection {
				let tls = try constructedTLS()
				let parameters = NWParametersBuilder.parameters { tls }
				applyProxy(to: parameters.parameters)

				try await withNetworkConnection(
					to: endpoint,
					using: parameters
				) { connection in
					try await use(.tls(connection))
				}
			} else {
				let parameters = NWParametersBuilder.parameters { ConnectionParameters.tcp(for: config) }
				applyProxy(to: parameters.parameters)

				try await withNetworkConnection(
					to: endpoint,
					using: parameters
				) { connection in
					try await use(.tcp(connection))
				}
			}

			return dial.failure
		} catch is CancellationError {
			return dial.failure
		} catch {
			noteTLSFailure(error)

			return dial.failure ?? ConnectionError.translating(error)
		}
	}

	/** Whether the dial that just ended is the one failure another dial with the
	 legacy suites could fix.

	 Everything the connection has done so far is part of the question: a
	 transport that connected, secured itself or saw the peer's certificate did
	 agree on a suite, and a close the owner asked for is not something to answer
	 with another dial.

	 A connection an STS policy pins never qualifies: the server promised a
	 secure transport, and a peer able to inject a handshake failure must not be
	 able to trade it for one with no forward secrecy. A server under STS that
	 offers only static-RSA suites is therefore unreachable. */
	private var failedForWantOfForwardSecrecy: Bool {
		switch phase {
		case .connecting, .closing(wasConnected: false): break
		case .idle, .connected, .closing(wasConnected: true), .finished: return false
		}

		return config.connectionRequiresTrustedCertificate == false
			&& SecureTransportSupport.retriesWithLegacyCipherSuites(
				afterErrorCode: dial.tlsFailureCode,
				legacySuitesAlreadyOffered: dial.offersLegacyCipherSuites,
				peerCertificateSeen: dial.trust?.certificateChain.isEmpty == false
			)
			&& closedByOwner == false
			&& dial.isSecured == false
	}

	/// Records the OSStatus of a TLS failure, which is what the legacy retry is
	/// decided from.
	private func noteTLSFailure(_ error: any Error) {
		switch error {
		case let .tls(code) as NWError:
			dial.tlsFailureCode = Int(code)
		case let error as NSError where SecureTransportSupport.isTLSError(error):
			dial.tlsFailureCode = error.code
		default:
			break
		}
	}

	private func use(_ connection: TransportConnection) async throws {
		dial.connection = connection
		let generation = dial.generation

		try Task.checkCancellation()

		/* Typed connections establish lazily when the first operation starts.
		 Network.framework holds sends behind DNS, proxy and TLS establishment;
		 a failed handshake is reported by the first async operation. So the
		 connection handed to us here has no TLS metadata yet, and what was
		 negotiated is only knowable once it reports itself ready. */
		let transitions = connection.stateTransitions()

		let readiness = Task { [weak self] in
			for await transition in transitions {
				switch transition {
				case .ready:
					await self?.onReady(generation: generation)
				case let .failed(error):
					await self?.onTransportFailure(error, generation: generation)
				}
			}
		}

		defer { readiness.cancel() }

		try await read(from: connection, generation: generation)
	}

	func onConnect() {
		cancelConnectTimeout()

		phase = .connected

		/* When a proxy is in use the remote endpoint is the proxy, not the
		 server, so report nil as the host contract asks. */
		events.yield(.connected(host: dial.proxy == nil ? connectedHost : nil))
	}

	/** The transport finished establishing, so the handshake — if there was
	 one — has run and its metadata is readable.

	 A WebSocket is not connected until its upgrade completes, which
	 ``onUpgraded(to:generation:)`` reports; a ready transport underneath one
	 is only the start of that. */
	func onReady(generation: Int) {
		guard generation == dial.generation, phase == .connecting, case .stream = config.transport else { return }

		config.diagnostics?.record(.transportReady)
		onConnect()
		onSecured()
	}

	/// The transport reported it cannot establish. Only an establishing
	/// connection is closed here: once ready, a drop is reported by the read
	/// that fails, and a close already under way keeps its own error.
	private func onTransportFailure(_ error: NWError, generation: Int) {
		guard generation == dial.generation, phase == .connecting else { return }

		config.diagnostics?.record(.transportFailed)
		noteTLSFailure(error)
		fail(with: ConnectionError.translating(error))
	}

	/** Reports the negotiated TLS session, once.

	 A plain TCP connection has no metadata to report and so never becomes
	 secured. Without an assurance there was no verdict on the certificate, and
	 what is reported then claims the least. */
	func onSecured() {
		guard dial.isSecured == false, let metadata = tlsMetadata else { return }

		dial.isSecured = true

		events.yield(.secured(NegotiatedSecurity(
			protocolVersion: sec_protocol_metadata_get_negotiated_tls_protocol_version(metadata),
			cipherSuite: sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata),
			leafCertificate: dial.trust?.certificateChain.first,
			assurance: dial.assurance ?? .unverified
		)))
	}
}
