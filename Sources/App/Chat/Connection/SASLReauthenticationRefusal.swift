// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Why signing in again cannot start.
enum SASLReauthenticationRefusal: Equatable {
	case notRegistered
	case exchangeInProgress
	case saslNotOffered
	case mechanismNotOffered(SASLMechanism)
	case mechanismUnavailable(SASLMechanism, SASLUnavailableReason)
	case noUsableMechanism

	var localizedDescription: String {
		switch self {
		case .notRegistered: String(localized: .IRC.saslReauthenticationRefusedNotRegistered)
		case .exchangeInProgress: String(localized: .IRC.saslReauthenticationRefusedInProgress)
		case .saslNotOffered: String(localized: .IRC.saslStatusNotOffered)
		case let .mechanismNotOffered(mechanism):
			String(localized: .IRC.saslReauthenticationRefusedMechanismNotOffered(mechanism.wireName))
		case let .mechanismUnavailable(mechanism, reason):
			String(localized: .IRC.saslReauthenticationRefusedMechanismUnavailable(
				mechanism.wireName,
				SASLAvailabilityText.describe(reason)
			))
		case .noUsableMechanism: String(localized: .IRC.saslReauthenticationRefusedNoUsableMechanism)
		}
	}
}
