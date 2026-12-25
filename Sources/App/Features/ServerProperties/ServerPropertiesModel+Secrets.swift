// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import SwiftUI

extension ServerPropertiesModel {
	/// One keychain-backed field: where the configuration keeps an edit of it
	/// and which keychain item stores it.
	enum SecretField: CaseIterable {
		case serverPassword
		case nicknamePassword
		case proxyPassword
		case saslBearerToken

		var pendingSecret: WritableKeyPath<ServerConfig, PendingKeychainSecret> {
			switch self {
			case .serverPassword: \.pendingPrimaryServerPassword
			case .nicknamePassword: \.pendingNicknamePassword
			case .proxyPassword: \.pendingProxyPassword
			case .saslBearerToken: \.pendingSASLBearerToken
			}
		}

		/// `nil` for the server password of a configuration with no endpoint.
		func keychainItem(in config: ServerConfig) -> KeychainItem? {
			switch self {
			case .serverPassword: config.serverList.first?.keychainItem
			case .nicknamePassword: config.nicknamePasswordKeychainItem
			case .proxyPassword: config.proxyPasswordKeychainItem
			case .saslBearerToken: config.saslBearerTokenKeychainItem
			}
		}
	}

	func secretText(_ field: SecretField) -> String {
		secretTexts[field] ?? ""
	}

	/// Setting a field to a different value marks it as typed into. A field
	/// whose stored secret could not be read does not change.
	func setSecretText(_ newValue: String, for field: SecretField) {
		guard newValue != secretText(field), readError(for: field) == nil else { return }
		secretTexts[field] = newValue
		editedSecretFields.insert(field)
	}

	func secretBinding(_ field: SecretField) -> Binding<String> {
		Binding(
			get: { self.secretText(field) },
			set: { self.setSecretText($0, for: field) }
		)
	}

	// MARK: - Reading

	/** Reads the window's secrets off the main actor.

	 `SecItemCopyMatching` is synchronous and answers at the keychain's pace, so
	 everything is read together and kept for as long as the window lives. */
	func loadSecrets() async {
		let secrets = await readSecrets(config.keychainItems)
		guard Task.isCancelled == false else { return }
		loadedSecrets = secrets
		showLoadedSecrets()
	}

	/// Shows what the last read found in every field the person has not typed
	/// into. A field they emptied counts as typed into.
	func showLoadedSecrets() {
		for field in SecretField.allCases where editedSecretFields.contains(field) == false {
			let stored = field.keychainItem(in: config).flatMap { loadedSecrets.values[$0] }
			secretTexts[field] = config[keyPath: field.pendingSecret].value(orStored: stored) ?? ""
		}
	}

	/// Why the stored secret behind `field` could not be read, and so cannot be
	/// changed.
	func readError(for field: SecretField) -> KeychainReadError? {
		field.keychainItem(in: config).flatMap { loadedSecrets.readError(for: $0) }
	}

	/// Whether the list shows a channel as having a key: an unflushed edit if
	/// there is one, and otherwise what the last keychain read found.
	func channelHasSecretKey(_ channel: ConversationConfig) -> Bool {
		channel.pendingSecretKey.value(orStored: loadedSecrets.values[channel.keychainItem])?.isEmpty == false
	}

	/** Describes the client certificate the connection sends, off the main
	 actor, and clears the description when it sends none.

	 The certificate is a persistent keychain reference, so naming it and
	 digesting it is a `SecItemCopyMatching` like the passwords. The view runs
	 this again whenever the reference changes, which cancels a read of the
	 previous one. */
	func loadCertificate() async {
		guard let reference = config.identityClientSideCertificate else {
			certificate = nil
			return
		}
		let details = await ClientCertificateLoader.certificate(for: reference)
		guard Task.isCancelled == false, reference == config.identityClientSideCertificate else { return }
		certificate = details
	}

	// MARK: - Submitting

	/// What submitting `field` asks the keychain to do. Only a field the person
	/// typed into carries an instruction; every other one hands back the edit
	/// the configuration already had, which is normally `.unchanged`.
	func submittedSecret(_ field: SecretField, pending: PendingKeychainSecret) -> PendingKeychainSecret {
		editedSecretFields.contains(field) ? .edited(secretText(field).trimmed) : pending
	}
}

private extension ServerConfig {
	/// The password edit of the endpoint the General pane shows.
	var pendingPrimaryServerPassword: PendingKeychainSecret {
		get { serverList.first?.pendingServerPassword ?? .unchanged }
		set {
			guard serverList.isEmpty == false else { return }
			serverList[0].pendingServerPassword = newValue
		}
	}
}
