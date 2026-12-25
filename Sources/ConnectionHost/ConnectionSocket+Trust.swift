// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import os

// MARK: - Trust

extension ConnectionSocket {
	/** Decides whether the handshake goes on with the chain `evaluation` judged,
	 and records why.

	 Runs inside Network.framework's async certificate validator: a recoverable
	 failure suspends the handshake while the application asks the user, so no
	 traffic needs to be buffered behind a separate trust gate. */
	func validateCertificate(_ evaluation: ServerTrustEvaluation, generation: Int) async -> Bool {
		guard generation == dial.generation, phase == .connecting else { return false }
		dial.trust = evaluation

		guard let failure = evaluation.failure else {
			config.diagnostics?.record(.certificateAccepted)
			dial.assurance = config.connectionShouldValidateCertificateChain ? .validated : .unverified

			return true
		}

		let serverAddress = config.serverAddress
		let failureDescription = Self.description(of: failure)
		guard !config.connectionRequiresTrustedCertificate else { return false }

		guard config.connectionShouldValidateCertificateChain else {
			ConnectionHostLog.connection.error(
				"Certificate chain for '\(serverAddress, privacy: .private(mask: .hash))' failed validation but the connection is configured to ignore that: \(failureDescription, privacy: .private)"
			)
			dial.assurance = .unverified

			return true
		}

		ConnectionHostLog.connection.error(
			"Certificate chain for '\(serverAddress, privacy: .private(mask: .hash))' failed validation: \(failureDescription, privacy: .private)"
		)

		guard failure.isRecoverable else {
			return false
		}

		if matchesAcceptedCertificate(evaluation) {
			ConnectionHostLog.connection.notice("The certificate is the one the user accepted for this server")
			dial.assurance = .acceptedByUser

			return true
		}

		guard await requestInsecureTrust() else { return false }
		dial.assurance = .acceptedByUser

		return true
	}

	/// Whether the server presented exactly the certificate the user accepted.
	private func matchesAcceptedCertificate(_ evaluation: ServerTrustEvaluation) -> Bool {
		guard let accepted = config.acceptedCertificateFingerprint,
		      let leaf = evaluation.certificateChain.first
		else {
			return false
		}

		return ServerTrustEvaluation.fingerprint(ofCertificate: leaf) == accepted
	}

	/// Why the chain was refused, for the certificate panel and the log.
	static func description(of failure: ServerTrustEvaluation.Failure) -> String {
		failure.description ?? String(localized: .ConnectionErrors.unknownError)
	}

	/** Asks the application whether to proceed with a chain the system refused.

	 The reply block is the application's to invoke, across XPC, and there are
	 real paths where it never is: the trust panel closed programmatically, or
	 the connection interrupted while it was open. Waiting on that forever
	 strands this actor — and with it the socket, the client proxy and the event
	 stream — for the life of a service process that every connection shares. So
	 the wait is bounded, and cancelling the connection ends it too. Both of
	 those answer `false`, which is the answer the system already gave. */
	private func requestInsecureTrust() async -> Bool {
		let (answers, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
		trustAnswer = continuation
		cancelConnectTimeout()

		client.requestInsecureCertificateTrust { trusted in
			continuation.yield(trusted)
			continuation.finish()
		}

		let deadline = Task {
			try? await Task.sleep(for: .seconds(Self.trustPromptTimeout), clock: .continuous)

			continuation.finish()
		}

		defer {
			deadline.cancel()
			trustAnswer = nil
			if phase == .connecting {
				scheduleConnectTimeout()
			}
		}

		for await trusted in answers {
			return trusted && phase == .connecting && Task.isCancelled == false
		}

		let identifier = uniqueIdentifier

		ConnectionHostLog.connection.error(
			"Certificate trust prompt for connection \(identifier, privacy: .public) went unanswered"
		)

		return false
	}
}
