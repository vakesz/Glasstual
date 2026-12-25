// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// One of the window's keychain-backed fields. It is off, with the reason under
/// it, while the stored secret could not be read.
struct ServerPropertiesSecretField: View {
	let title: LocalizedStringResource
	let model: ServerPropertiesModel
	let field: ServerPropertiesModel.SecretField
	var hint: LocalizedStringResource?

	var body: some View {
		let error = model.readError(for: field)
		SecureField(title, text: model.secretBinding(field))
			.disabled(error != nil)
			.accessibilityHint(hint.map { Text($0) } ?? Text(verbatim: ""))
			.accessibilityIdentifier(identifier)
		if let error {
			ServerPropertiesSecretFailure(error: error, model: model)
		}
	}

	private var identifier: String {
		switch field {
		case .serverPassword: AccessibilityIdentifier.serverPropertiesServerPassword
		case .nicknamePassword: AccessibilityIdentifier.serverPropertiesNicknamePassword
		case .proxyPassword: AccessibilityIdentifier.serverPropertiesProxyPassword
		case .saslBearerToken: AccessibilityIdentifier.serverPropertiesBearerToken
		}
	}
}

/// Why a secret of this window could not be read, with a way to try again.
struct ServerPropertiesSecretFailure: View {
	let error: KeychainReadError
	let model: ServerPropertiesModel

	var body: some View {
		KeychainReadFailureNotice(reason: error.localizedDescription) {
			Task { await model.loadSecrets() }
		}
	}
}
