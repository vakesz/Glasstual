// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The questions a secure DCC peer's certificate raises, and what their
/// buttons stand for.
enum DCCTrustRequests {
	/// The question about a peer whose certificate differs from the saved one.
	/// Cancel is the default and the way out; replacing the saved certificate
	/// is destructive and never on Return.
	static func changedCertificate(
		_ id: String, peer nickname: String, saved: DCCPeerPin, presented fingerprint: DCCCertificateFingerprint
	) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.DCC.changedTitle(peer: nickname),
			body: PromptStrings.DCC.changedBody(
				peer: nickname, trustedOn: saved.firstTrusted, saved: saved.fingerprint, presented: fingerprint
			),
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: PromptStrings.DCC.replaceSavedCertificate,
			destructiveButton: .alternate,
			cancelButton: .default,
			style: .critical,
			sensitivity: .security,
			keywords: [.default: .reject, .alternate: .replace],
			reference: id,
			accessibilityIdentifier: AccessibilityIdentifier.dccCertificateChanged
		)
	}

	/// The question about a peer seen for the first time.
	static func firstUse(
		_ id: String, peer nickname: String, network: String, fingerprint: DCCCertificateFingerprint
	) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.DCC.verifyTitle(peer: nickname),
			body: PromptStrings.DCC.verifyBody(peer: nickname, network: network, fingerprint: fingerprint),
			defaultButton: PromptStrings.DCC.trustAndRemember,
			alternateButton: PromptStrings.Action.cancel,
			otherButton: PromptStrings.DCC.trustOnce,
			sensitivity: .security,
			keywords: [.default: .remember, .alternate: .reject, .other: .once],
			reference: id,
			accessibilityIdentifier: AccessibilityIdentifier.dccCertificateFirstUse
		)
	}

	/// The question about a peer that presented no certificate although one is
	/// saved for its nickname. Cancel is the default; letting it in is the
	/// destructive alternate, never on Return.
	static func unidentifiedPeer(_ id: String, peer nickname: String, saved pin: DCCPeerPin) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.DCC.unidentifiedTitle(peer: nickname),
			body: PromptStrings.DCC.unidentifiedBody(peer: nickname, trustedOn: pin.firstTrusted, saved: pin.fingerprint),
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: PromptStrings.DCC.connectWithoutVerifying,
			destructiveButton: .alternate,
			cancelButton: .default,
			style: .critical,
			sensitivity: .security,
			keywords: [.default: .reject, .alternate: .once],
			reference: id
		)
	}

	/// The question before a file goes to a person who presented no certificate
	/// and has none saved. Cancel is the default; sending is the destructive
	/// alternate, never on Return.
	static func unidentifiedRecipient(_ id: String, peer nickname: String, filename: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.DCC.unidentifiedRecipientTitle(peer: nickname),
			body: PromptStrings.DCC.unidentifiedRecipientBody(peer: nickname, filename: filename),
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: PromptStrings.DCC.sendWithoutVerifying,
			destructiveButton: .alternate,
			cancelButton: .default,
			style: .warning,
			sensitivity: .security,
			keywords: [.default: .reject, .alternate: .once],
			reference: id
		)
	}

	/** The answer an alert button stands for.

	 For a changed certificate only the alternate button, which is destructive
	 and never on Return, replaces the pin; for a missing one only that button
	 lets the peer in, for this connection. Anything else refuses. */
	static func answer(for response: AlertResponse, kind: DCCTrustQuestion.Kind) -> DCCTrustAnswer {
		switch (response, kind) {
		case (.alternate, .changed): .replace
		case (.alternate, .unidentified): .once
		case (_, .changed), (_, .unidentified): .reject
		case (.default, .firstUse): .remember
		case (.other, .firstUse): .once
		case (.alternate, .firstUse): .reject
		}
	}
}
