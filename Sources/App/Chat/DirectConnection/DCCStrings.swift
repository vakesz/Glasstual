// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension PromptStrings {
	/// Questions about the certificate a secure DCC peer presents.
	enum DCC {
		static func verifyTitle(peer: String) -> String {
			String(localized: .Prompts.dccVerifyCertificateTitle(peer))
		}

		static func verifyBody(peer: String, network: String, fingerprint: DCCCertificateFingerprint) -> String {
			String(localized: .Prompts.dccVerifyCertificateBody(peer, network, fingerprint.grouped.joined(separator: "\n")))
		}

		static var trustAndRemember: String {
			String(localized: .Prompts.dccTrustAndRemember)
		}

		static var trustOnce: String {
			String(localized: .Prompts.dccTrustOnce)
		}

		static func changedTitle(peer: String) -> String {
			String(localized: .Prompts.dccCertificateChangedTitle(peer))
		}

		static func changedBody(
			peer: String,
			trustedOn date: Date,
			saved: DCCCertificateFingerprint,
			presented: DCCCertificateFingerprint
		) -> String {
			String(localized: .Prompts.dccCertificateChangedBody(
				peer,
				date.formatted(date: .long, time: .omitted),
				saved.grouped.joined(separator: "\n"),
				presented.grouped.joined(separator: "\n")
			))
		}

		static var replaceSavedCertificate: String {
			String(localized: .Prompts.dccReplaceSavedCertificate)
		}

		static func unidentifiedTitle(peer: String) -> String {
			String(localized: .Prompts.dccPeerUnidentifiedTitle(peer))
		}

		static func unidentifiedBody(peer: String, trustedOn date: Date, saved: DCCCertificateFingerprint) -> String {
			String(localized: .Prompts.dccPeerUnidentifiedBody(
				peer,
				date.formatted(date: .long, time: .omitted),
				saved.grouped.joined(separator: "\n")
			))
		}

		static func unidentifiedRecipientTitle(peer: String) -> String {
			String(localized: .Prompts.dccRecipientUnidentifiedTitle(peer))
		}

		static func unidentifiedRecipientBody(peer: String, filename: String) -> String {
			String(localized: .Prompts.dccRecipientUnidentifiedBody(peer, filename))
		}

		static var sendWithoutVerifying: String {
			String(localized: .Prompts.dccSendWithoutVerifying)
		}

		static var connectWithoutVerifying: String {
			String(localized: .Prompts.dccConnectWithoutVerifying)
		}
	}
}

nonisolated extension ConnectionSafetyStrings.SecureDCC {
	/// The wording for a secure failure, or `nil` for one any connection
	/// can have.
	static func message(for error: DCCTransferError, peer: String) -> String? {
		switch error {
		case .weakPeerCertificate: weakKey(peer: peer)
		case .peerCertificateRequired: certificateRequired(peer: peer)
		case .peerCertificateRejected: certificateRejected(peer: peer)
		case let .tlsHandshakeFailed(reason): handshakeFailed(peer: peer, reason: reason)
		case .identityUnavailable: identityUnavailable(peer: peer)
		default: nil
		}
	}
}
