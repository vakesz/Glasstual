// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import ConnectionCore
import Foundation

/// Presents native certificate panels, one at a time. The requesting connection
/// owns the decision.
@MainActor
final class CertificatePresenter: CertificatePresenting {
	/// A request's place in the queue, which its owner keeps alive.
	private struct Reservation {
		let identifier: UUID
		weak var request: CertificateTrustRequest?
	}

	/// Where a connection's summary is stated in the conversation.
	private let prompts: any PromptPresenting
	/// The first is being asked, or waits for its certificate.
	private var reservations: [Reservation] = []

	init(prompts: any PromptPresenting) {
		self.prompts = prompts
	}

	func beginTrustRequest(
		retention: CertificateTrustRetention,
		decided: @escaping (Bool) -> Void
	) -> CertificateTrustRequest {
		let identifier = UUID()
		let request = CertificateTrustRequest(
			waitsForTurn: reservations.isEmpty == false,
			present: { information, answer in
				Self.presentTrustPrompt(information, retention: retention, decided: answer)
			},
			decided: { [weak self] trusted in
				decided(trusted)
				self?.endReservation(identifier)
			}
		)
		reservations.append(Reservation(identifier: identifier, request: request))
		return request
	}

	private func endReservation(_ identifier: UUID) {
		reservations.removeAll { $0.identifier == identifier }
		reservations.first?.request?.takeTurn()
	}

	/// The body of the trust panel, ending in what continuing stores.
	static func trustPromptBody(serverName: String, retention: CertificateTrustRetention) -> String {
		let body = PromptStrings.TransportSecurity.certificateFailureBody(serverName: serverName)
		return switch retention {
		case .connectionOnly: body
		case .remembered: body + "\n\n" + String(localized: .ServerApprovals.certificateIsRemembered)
		case .replacesRemembered: body + "\n\n" + String(localized: .ServerApprovals.certificateReplacesRemembered)
		}
	}

	private static func presentTrustPrompt(
		_ information: SecureConnectionInformation,
		retention: CertificateTrustRetention,
		decided: @escaping (Bool) -> Void
	) -> (() -> Void)? {
		guard
			let serverName = information.serverName,
			let trust = SecureTransportSupport.trust(
				fromCertificateChain: information.certificateChain,
				policyName: ServerTrustEvaluation.policyName(forServerAddress: serverName)
			)
		else { return nil }
		let panel = TrustPanelPresenter.present(
			in: nil,
			body: trustPromptBody(serverName: serverName, retention: retention),
			title: PromptStrings.TransportSecurity.certificateFailureTitle(serverName: serverName),
			defaultButton: PromptStrings.Action.continueAction,
			alternateButton: PromptStrings.Action.cancel,
			trust: trust,
			accessibilityIdentifier: AccessibilityIdentifier.certificateTrust,
			completion: decided
		)
		return { panel.dismiss() }
	}

	/// Shows a certificate chain forwarded by a bouncer, without a trust decision.
	func presentChain(_ trust: SecTrust, title: String, closeButton: String) {
		show(title: title, body: "", closeButton: closeButton, trust: trust) {
			NSApp.mainWindow
		}
	}

	/// The summary of a secure connection, stated in the conversation. Close
	/// is the default and the way out.
	static func summaryRequest(title: String, body: String, closeButton: String) -> AlertRequest {
		AlertRequest(
			title: title,
			body: body,
			defaultButton: closeButton,
			alternateButton: String(localized: .InlinePrompts.showCertificate),
			cancelButton: .default,
			keywords: [.default: .ok, .alternate: .open]
		)
	}

	/** Shows what a secure connection negotiated, without a decision to make.

	 Dialogs open the certificate panel. The conversation states the summary
	 where the reader asked for it, with a button to the same panel: reading a
	 certificate chain needs the panel either way. A trust decision is never
	 made here; that stays the panel's in both styles. */
	private func show(title: String, body: String, closeButton: String, trust: SecTrust, parent: @escaping () -> NSWindow?) {
		let openPanel = {
			_ = TrustPanelPresenter.present(
				in: parent(),
				body: body,
				title: title,
				defaultButton: closeButton,
				alternateButton: nil,
				trust: trust
			)
		}
		guard SettingsKeys.Interaction.style.value == .conversation else {
			openPanel()
			return
		}
		let request = Self.summaryRequest(title: title, body: body, closeButton: closeButton)
		Task {
			let answer = await prompts.ask(request, about: PromptScope(origin: .conversation))
			if answer.response == .alternate {
				openPanel()
			}
		}
	}

	/// Shows the negotiated protocol, cipher and certificate chain.
	func presentSummary(for information: SecureConnectionInformation) {
		let cipherSuite = information.cipherSuite

		guard
			let serverName = information.serverName,
			let trust = SecureTransportSupport.trust(
				fromCertificateChain: information.certificateChain,
				policyName: ServerTrustEvaluation.policyName(forServerAddress: serverName)
			)
		else { return }

		let cipherStatus: PromptCipherStatus = SecureTransportSupport.isCipherSuiteLegacy(cipherSuite)
			? .deprecated
			: .current
		let summary = PromptStrings.TransportSecurity.cipherSummary(
			policyName: SecureTransportSupport.description(forProtocolType: information.protocolVersion),
			cipherSuite: SecureTransportSupport.description(forCipherSuite: cipherSuite),
			status: cipherStatus
		)
		var body = PromptStrings.TransportSecurity.certificateSummary(
			policyName: serverName,
			cipherSummary: summary
		)

		if let failure = information.trustFailureDescription {
			body += "\n\n" + PromptStrings.TransportSecurity.trustFailure(failure)
		}

		show(
			title: PromptStrings.TransportSecurity.encryptedConnectionTitle(policyName: serverName),
			body: body,
			closeButton: PromptStrings.Action.close,
			trust: trust
		) {
			NSApp.keyWindow
		}
	}
}
