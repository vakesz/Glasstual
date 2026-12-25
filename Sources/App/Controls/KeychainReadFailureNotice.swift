// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// Says why a password or key cannot be changed, under the field that is turned
/// off for it, and offers to read the keychain again.
struct KeychainReadFailureNotice: View {
	/// The reason macOS gave.
	let reason: String
	let retry: () -> Void

	var body: some View {
		HStack(alignment: .firstTextBaseline) {
			ValidationMessageLabel(String(localized: .KeychainCredentials.keychainReadFailedValue(reason)))
			Spacer(minLength: UISpacing.regular)
			Button(.Prompts.keychainRetrySave, action: retry)
		}
	}
}
