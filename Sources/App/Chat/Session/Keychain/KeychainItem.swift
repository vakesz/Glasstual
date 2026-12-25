/* *********************************************************************
 *
 *         Copyright (c) 2015 - 2018 Codeux Software, LLC
 *     Please see ACKNOWLEDGEMENT for additional information.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 *  * Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *  * Neither the name of "Codeux Software, LLC", nor the names of its
 *    contributors may be used to endorse or promote products derived
 *    from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *********************************************************************** */

import CocoaExtensions
import Foundation
import Security

/// One of the secrets Glasstual keeps out of its property lists, named by
/// the model that owns it rather than by the label and service-name strings it
/// expands to. Every secret is scoped to the owning model's `uniqueIdentifier`,
/// which is what the associated value carries.
nonisolated enum KeychainItem: Sendable, Equatable, Hashable {
	case nicknamePassword(String)
	case proxyPassword(String)
	case serverPassword(String)
	case channelSecretKey(String)
	/// The base64 raw representation of the P-256 key SASL ECDSA signs with.
	case saslSigningKey(String)
	/// The OAuth 2.0 bearer token SASL OAUTHBEARER signs in with.
	case saslBearerToken(String)
	/// The base64 X9.63 representation of the P-256 key behind one network's
	/// secure DCC certificate.
	case dccIdentityKey(String)
	/// The base64 DER of one network's self-signed secure DCC certificate.
	case dccIdentityCertificate(String)

	/// `kSecAttrLabel`. This is what Keychain Access shows the user.
	var label: String {
		switch self {
		case .nicknamePassword: "Glasstual (NickServ)"
		case .proxyPassword: "Glasstual (Proxy Server Password)"
		case .serverPassword: "Glasstual (Server Password)"
		case .channelSecretKey: "Glasstual (Channel JOIN Key)"
		case .saslSigningKey: "Glasstual (SASL ECDSA Key)"
		case .saslBearerToken: "Glasstual (SASL OAuth Token)"
		case .dccIdentityKey: "Glasstual (Secure DCC Key)"
		case .dccIdentityCertificate: "Glasstual (Secure DCC Certificate)"
		}
	}

	/// `kSecAttrService`. The prefix names the kind of secret; the suffix is the
	/// owning model's unique identifier.
	var service: String {
		switch self {
		case let .nicknamePassword(identifier): "glasstual.nickserv.\(identifier)"
		case let .proxyPassword(identifier): "glasstual.proxy-server.\(identifier)"
		case let .serverPassword(identifier): "glasstual.server.\(identifier)"
		case let .channelSecretKey(identifier): "glasstual.channel-key.\(identifier)"
		case let .saslSigningKey(identifier): "glasstual.sasl-ecdsa.\(identifier)"
		case let .saslBearerToken(identifier): "glasstual.sasl-oauthbearer.\(identifier)"
		case let .dccIdentityKey(identifier): "glasstual.dcc-identity-key.\(identifier)"
		case let .dccIdentityCertificate(identifier): "glasstual.dcc-identity-certificate.\(identifier)"
		}
	}

	/** The `kSecAttrService` actually stored: ``service``, except in a Debug
	 build running the unit tests or a UI review, where it is prefixed.

	 Those runs set `GLASSTUAL_UI_REVIEW_SUITE` or
	 `GLASSTUAL_UI_REVIEW_DIRECTORY` to keep off the user's real settings and
	 files, and the prefix does the same for secrets: the tests run inside the
	 application and share its access group, so without it a test item and a
	 real one with the same identifier would be one item. The review directory's
	 name is part of the prefix, so two runs never share an item either.
	 ``service`` is what a shipping build writes, and what every other reader of
	 these names asks for. */
	var storedService: String {
		KeychainStore.isolatedServicePrefix + service
	}

	/// The stored secret, or `nil` when the item is absent or unreadable.
	var password: String? {
		guard case let .present(password) = passwordRead else { return nil }
		return password
	}

	/// The stored secret with the reason a read came back empty kept: an item
	/// that is not there is ``KeychainReadResult/absent``, and any other
	/// refusal is ``KeychainReadResult/unreadable(_:)``.
	var passwordRead: KeychainReadResult {
		KeychainStore.readPasswordResult(service: storedService)
	}

	/// Writes `password`, creating the item when it does not exist yet.
	@discardableResult
	func write(_ password: String) -> Bool {
		KeychainStore.modifyOrAddItem(label, newPassword: password, service: storedService) == errSecSuccess
	}

	@discardableResult
	func delete() -> Bool {
		KeychainStore.deleteItem(service: storedService) == errSecSuccess
	}

	/// Writes or deletes the item so it matches `secret`. `.unchanged` leaves
	/// whatever is stored alone.
	@discardableResult
	func apply(_ secret: PendingKeychainSecret) -> KeychainWriteResult {
		let status: OSStatus
		switch secret {
		case .unchanged: return .saved
		case let .set(password):
			status = KeychainStore.modifyOrAddItem(label, newPassword: password, service: storedService)
		case .cleared:
			status = KeychainStore.deleteItem(service: storedService)
			if status == errSecItemNotFound {
				return .saved
			}
		}
		return status == errSecSuccess ? .saved : .failed(status)
	}
}

/// The result of a requested secret edit. Failure preserves the pending edit.
nonisolated enum KeychainWriteResult: Sendable, Equatable {
	case saved
	case failed(OSStatus)

	func get() throws {
		if case let .failed(status) = self {
			throw KeychainWriteError(status: status)
		}
	}
}

nonisolated struct KeychainWriteError: Error, LocalizedError, Sendable {
	let status: OSStatus

	var errorDescription: String? {
		SecCopyErrorMessageString(status, nil) as String?
	}
}

/// Serializes each batch without suspension between its individual mutations.
actor KeychainWriter {
	static let shared = KeychainWriter()

	func apply(_ edits: [KeychainItem: PendingKeychainSecret]) async throws {
		try Task.checkCancellation()
		for (item, edit) in edits {
			try item.apply(edit).get()
		}
	}
}
