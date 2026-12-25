// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Why a SCRAM exchange failed.
nonisolated enum SCRAMClientErrorCode: Sendable {
	case invalidState
	case malformedServerMessage
	case nonceMismatch
	case iterationCountTooLow
	case serverRejected
	case serverSignatureMismatch
	case keyDerivationFailed
	case iterationCountTooHigh
	/// RFC 5802 §5.1: the server sent `m=`, a mandatory extension this
	/// client does not understand, which must fail the exchange.
	case unsupportedMandatoryExtension
}

/// A failed SCRAM exchange.
nonisolated struct SCRAMClientError: LocalizedError {
	let code: SCRAMClientErrorCode
	/// What went wrong, in terms of the exchange. Not localized: it names wire
	/// attributes and is shown after a localized lead-in.
	let reason: String

	var errorDescription: String? {
		reason
	}
}
