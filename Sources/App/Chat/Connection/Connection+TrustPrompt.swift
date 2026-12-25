// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

/// What continuing past the certificate panel does beyond this connection.
enum CertificateTrustRetention {
	/// The server list has no entry for this host and port, where the user
	/// could remove the certificate, so the answer covers this connection.
	case connectionOnly
	/// The certificate is remembered for the server.
	case remembered
	/// Another certificate is remembered for the server, and this one takes its place.
	case replacesRemembered
}

extension Connection {
	private var certificatePresenter: (any CertificatePresenting)? {
		session?.environment.services.certificates
	}

	private var serverApprovals: ServerApprovalStore? {
		session?.environment.services.serverApprovals
	}

	private var canDecideCertificateTrust: Bool {
		!terminal && !isDisconnecting && session?.canContinueConnecting == true && session?.socket === self
	}

	private var certificateTrustRetention: CertificateTrustRetention {
		guard session?.listsServer(host: config.serverAddress, port: config.serverPort) == true else {
			return .connectionOnly
		}
		return config.acceptedCertificateFingerprint == nil ? .remembered : .replacesRemembered
	}

	func showCertificateDetails() {
		remoteObjectProxy()?.exportSecureConnectionInformation { [weak self] information in
			Task { @MainActor [weak self] in
				self?.certificatePresenter?.presentSummary(for: information)
			}
		}
	}

	func requestCertificateTrust(_ response: @escaping TrustDecisionHandler) {
		guard
			!config.connectionRequiresTrustedCertificate,
			canDecideCertificateTrust, certificateTrustRequest == nil,
			let certificatePresenter
		else {
			response(false)
			return
		}
		let retention = certificateTrustRetention
		let request = certificatePresenter.beginTrustRequest(retention: retention) { [weak self] trusted in
			let canTrust = self?.canDecideCertificateTrust == true
			let shown = self?.certificateTrustRequest?.information?.certificateChain.first
			self?.certificateTrustRequest = nil
			if trusted, canTrust, retention != .connectionOnly, let shown {
				self?.rememberCertificate(shown)
			}
			response(trusted && canTrust)
		}
		certificateTrustRequest = request
		guard let proxy = remoteObjectProxy(errorHandler: { [weak request] _ in
			Task { @MainActor [weak request] in request?.cancel() }
		}) else {
			request.cancel()
			return
		}
		proxy.exportSecureConnectionInformation { [weak self, weak request] information in
			Task { @MainActor [weak self, weak request] in
				guard let request else { return }
				guard let self, canDecideCertificateTrust, certificateTrustRequest === request else {
					request.cancel()
					return
				}
				request.present(information)
			}
		}
	}

	private func rememberCertificate(_ certificate: Data) {
		serverApprovals?.rememberCertificate(
			fingerprint: ServerTrustEvaluation.fingerprint(ofCertificate: certificate),
			forHost: config.serverAddress,
			port: config.serverPort
		)
	}

	func cancelCertificateTrustRequest() {
		let request = certificateTrustRequest
		certificateTrustRequest = nil
		request?.cancel()
	}
}
