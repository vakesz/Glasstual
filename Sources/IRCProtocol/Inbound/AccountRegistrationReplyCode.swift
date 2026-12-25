// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The codes `FAIL REGISTER`, `FAIL VERIFY` and `FAIL * ACCOUNT_REQUIRED`
/// carry under `draft/account-registration`.
public nonisolated enum AccountRegistrationReplyCode: String, Sendable, CaseIterable {
	case accountExists = "ACCOUNT_EXISTS"
	case badAccountName = "BAD_ACCOUNT_NAME"
	case accountNameMustBeNickname = "ACCOUNT_NAME_MUST_BE_NICK"
	case needNickname = "NEED_NICK"
	case alreadyAuthenticated = "ALREADY_AUTHENTICATED"
	case weakPassword = "WEAK_PASSWORD"
	case unacceptablePassword = "UNACCEPTABLE_PASSWORD"
	case invalidEmail = "INVALID_EMAIL"
	case unacceptableEmail = "UNACCEPTABLE_EMAIL"
	case completeConnectionRequired = "COMPLETE_CONNECTION_REQUIRED"
	case invalidCode = "INVALID_CODE"
	case temporarilyUnavailable = "TEMPORARILY_UNAVAILABLE"
	case accountRequired = "ACCOUNT_REQUIRED"
}
