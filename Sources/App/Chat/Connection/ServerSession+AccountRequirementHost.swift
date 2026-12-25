// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession: AccountRequirementHost {
	var isRegisteringAccount: Bool {
		accountRegistration.stage.isIdle == false
	}

	var offersRegistrationBeforeWelcome: Bool {
		isCapabilityEnabled(.accountRegistration) && offeredAccountRegistration.beforeConnect
	}

	func stopReconnecting(closed: @escaping @MainActor () -> Void) {
		addDisconnectCallback { [weak self] in
			guard let self, isTerminating == false, connectionState.canConnect else { return }
			cancelReconnect()
			closed()
		}
	}

	func askForAccount(offersRegistration: Bool) {
		let request = AlertRequest(
			title: String(localized: .AccountRegistration.accountRequiredTitle(networkNameAlt)),
			body: String(localized: .AccountRegistration.accountRequiredBody),
			defaultButton: String(localized: .AccountRegistration.accountRequiredSignIn),
			alternateButton: String(localized: .Prompts.cancel),
			otherButton: offersRegistration ? String(localized: .AccountRegistration.accountRequiredRegister) : nil,
			keywords: [.default: .signIn, .alternate: .cancel, .other: .register],
			accessibilityIdentifier: AccessibilityIdentifier.accountRequired
		)
		requestAnswer(
			request,
			boundToConnection: false,
			isCurrent: { $0.connectionState.canConnect },
			unattended: .alternate,
			revealsMainWindow: false,
			answer: { session, answer in
				switch answer.response {
				case .default: session.environment.services.openAccountWindow(session, .signIn)
				case .other: session.environment.services.openAccountWindow(session, .registration)
				case .alternate: break
				}
			}
		)
	}
}
