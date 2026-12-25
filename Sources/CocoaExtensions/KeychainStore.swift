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

import Foundation
import os
import Security

private let keychainLogger = Logger(
	subsystem: Logging.frameworkSubsystem,
	category: "Keychain"
)

/// The `SecItem` calls behind the secrets an application stores.
///
/// Every item is written to, looked up in and deleted from one keychain access
/// group, ``accessGroup``. The application declares its own group, and the IRC
/// connection host — which holds only its own — cannot read any of them.
public enum KeychainStore {
	/// Prepended to every stored service name in a Debug test or UI-review run:
	/// `glasstual.tests.`, then the review directory's name and a dot when one
	/// is set. Empty otherwise, and always empty in a Release build.
	public static let isolatedServicePrefix: String = {
		#if DEBUG
			let environment = ProcessInfo.processInfo.environment
			let isIsolatedRun = ["GLASSTUAL_UI_REVIEW_SUITE", "GLASSTUAL_UI_REVIEW_DIRECTORY"].contains {
				environment[$0]?.isEmpty == false
			}
			guard isIsolatedRun else { return "" }
			let run = environment["GLASSTUAL_UI_REVIEW_DIRECTORY"].map { ($0 as NSString).lastPathComponent } ?? ""
			return "glasstual.tests." + (run.isEmpty ? "" : run + ".")
		#else
			return ""
		#endif
	}()

	#if DEBUG
		/** Deletes every item this run stored, found by ``isolatedServicePrefix``.
		 Does nothing outside a test or review run. Returns whether every
		 matching item is gone. */
		@discardableResult
		public static func deleteIsolatedItems() -> Bool {
			guard isolatedServicePrefix.isEmpty == false else { return true }
			var query: [CFString: Any] = [
				kSecClass: kSecClassGenericPassword,
				kSecUseDataProtectionKeychain: true,
				kSecMatchLimit: kSecMatchLimitAll,
				kSecReturnAttributes: true,
			]
			if let accessGroup {
				query[kSecAttrAccessGroup] = accessGroup
			}
			var result: CFTypeRef?
			let status = SecItemCopyMatching(query as CFDictionary, &result)
			guard status == errSecSuccess else { return status == errSecItemNotFound }
			let services = (result as? [[CFString: Any]] ?? []).compactMap { $0[kSecAttrService] as? String }
			var removedAll = true
			for service in Set(services) where service.hasPrefix(isolatedServicePrefix) {
				let deleted = deleteItem(service: service)
				removedAll = removedAll && (deleted == errSecSuccess || deleted == errSecItemNotFound)
			}
			return removedAll
		}
	#endif

	/** The one keychain access group these calls name, on every operation.

	 It is the first group of the running process's `keychain-access-groups`
	 entitlement, read from the process's own signature rather than spelled out
	 here: the string carries a team prefix the source does not know. That is
	 also the group an add without one lands in. Naming it on every lookup means
	 the answer is an item in this group and no other, so an item another group
	 holds under the same service cannot shadow it.

	 `nil` in a process whose signature carries no such entitlement: there is no
	 group to name, and `SecItem` is left to its own default. */
	private static let accessGroup: String? = {
		guard let task = SecTaskCreateFromSelf(nil) else {
			keychainLogger.error("Could not read this process's own signature to name a keychain access group")

			return nil
		}
		let entitlement = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil)
		guard let group = (entitlement as? [String])?.first else {
			keychainLogger.error("This process is entitled to no keychain access group")

			return nil
		}

		return group
	}()

	@discardableResult
	public static func deleteItem(service: String) -> OSStatus {
		SecItemDelete(identityQuery(service: service) as CFDictionary)
	}

	@discardableResult
	public static func modifyOrAddItem(
		_ name: String,
		newPassword: String?,
		service: String
	) -> OSStatus {
		var changes: [CFString: Any] = [
			kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
		]
		if let newPassword {
			changes[kSecValueData] = Data(newPassword.utf8)
		}
		let query = identityQuery(service: service)
		let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
		guard status == errSecItemNotFound else {
			return status
		}
		guard let newPassword, newPassword.isEmpty == false else {
			return errSecParam
		}

		/* An add can still collide: another process may have created the item
		 between the two calls, or one may exist with attributes this add does
		 not repeat. Updating the existing item is what the caller asked for,
		 so a duplicate is a second chance rather than a dropped password. */
		let addStatus = addItem(name, password: newPassword, service: service)
		return switch addStatus {
		case errSecDuplicateItem: SecItemUpdate(query as CFDictionary, changes as CFDictionary)
		default: addStatus
		}
	}

	/// Creates the item, reporting the `OSStatus` so a caller can tell a
	/// collision from a refusal.
	private static func addItem(
		_ name: String,
		password: String,
		service: String
	) -> OSStatus {
		var query = identityQuery(service: service)
		/* Written once, at creation, and never looked up by: these are the two
		 attributes Keychain Access lets the user edit. */
		query[kSecAttrLabel] = name
		query[kSecAttrDescription] = "application password"
		query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		query[kSecValueData] = Data(password.utf8)
		return SecItemAdd(query as CFDictionary, nil)
	}

	/// The stored secret. Only `errSecItemNotFound` counts as absent. Any other
	/// status, or data that is not UTF-8, is unreadable, so a caller never
	/// mistakes a refused read for an empty keychain.
	public static func readPasswordResult(service: String) -> KeychainReadResult {
		var query = identityQuery(service: service)
		query[kSecMatchLimit] = kSecMatchLimitOne
		query[kSecReturnData] = true

		var result: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &result)
		switch status {
		case errSecSuccess:
			guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
				return .unreadable(errSecDecode)
			}
			return .present(value)
		case errSecItemNotFound:
			return .absent
		default:
			return .unreadable(status)
		}
	}

	/// The attributes that name one item and nothing else. Everything a user can
	/// rename in Keychain Access stays out of it, so renaming an item there does
	/// not hide it from the update that follows.
	///
	/// `kSecUseDataProtectionKeychain` is what makes ``accessGroup`` mean
	/// anything: without it macOS answers from the legacy file-based keychain,
	/// which has no access groups and ignores the attribute in silence.
	private static func identityQuery(service: String) -> [CFString: Any] {
		var query: [CFString: Any] = [
			kSecClass: kSecClassGenericPassword,
			kSecAttrService: service,
			kSecUseDataProtectionKeychain: true,
		]
		if let accessGroup {
			query[kSecAttrAccessGroup] = accessGroup
		}

		return query
	}
}

/// What reading a keychain secret came to.
public enum KeychainReadResult: Equatable, Sendable {
	/// No such item exists.
	case absent
	case present(String)
	/// The item may exist, but the keychain refused or garbled the read.
	case unreadable(OSStatus)
}
