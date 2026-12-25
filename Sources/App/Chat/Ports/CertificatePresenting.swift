// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Security

@MainActor
protocol CertificatePresenting: AnyObject {
	/// Reserves a prompt, shown once the prompts reserved before it are
	/// answered. `retention` says what continuing stores, which the panel tells
	/// the user.
	func beginTrustRequest(
		retention: CertificateTrustRetention,
		decided: @escaping (Bool) -> Void
	) -> CertificateTrustRequest
	func presentSummary(for information: SecureConnectionInformation)
	func presentChain(_ trust: SecTrust, title: String, closeButton: String)
}
