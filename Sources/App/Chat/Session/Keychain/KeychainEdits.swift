// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The secrets a configuration owns, and the edits to them that have not
/// reached the keychain yet.
nonisolated extension ServerConfig {
	var pendingKeychainEdits: KeychainPersistence.Edits {
		var edits: KeychainPersistence.Edits = [
			nicknamePasswordKeychainItem: pendingNicknamePassword,
			proxyPasswordKeychainItem: pendingProxyPassword,
			saslSigningKeyKeychainItem: pendingSASLSigningKey,
			saslBearerTokenKeychainItem: pendingSASLBearerToken,
		]
		for server in serverList {
			edits[server.keychainItem] = server.pendingServerPassword
		}
		for conversation in conversationList {
			edits[conversation.keychainItem] = conversation.pendingSecretKey
		}
		return edits.filter { $0.value != .unchanged }
	}

	/// The secrets filed under the session itself rather than one of its servers or channels.
	var sessionKeychainItems: [KeychainItem] {
		[nicknamePasswordKeychainItem, proxyPasswordKeychainItem, saslSigningKeyKeychainItem, saslBearerTokenKeychainItem]
	}

	var keychainItems: [KeychainItem] {
		sessionKeychainItems + serverList.map(\.keychainItem) + conversationList.map(\.keychainItem)
	}

	mutating func acknowledgeKeychainEdits(_ edits: KeychainPersistence.Edits) {
		if edits[nicknamePasswordKeychainItem] == pendingNicknamePassword {
			pendingNicknamePassword = .unchanged
		}
		if edits[proxyPasswordKeychainItem] == pendingProxyPassword {
			pendingProxyPassword = .unchanged
		}
		if edits[saslSigningKeyKeychainItem] == pendingSASLSigningKey {
			pendingSASLSigningKey = .unchanged
		}
		if edits[saslBearerTokenKeychainItem] == pendingSASLBearerToken {
			pendingSASLBearerToken = .unchanged
		}
		for index in serverList.indices where edits[serverList[index].keychainItem] == serverList[index].pendingServerPassword {
			serverList[index].pendingServerPassword = .unchanged
		}
		for index in conversationList.indices {
			conversationList[index].acknowledgeKeychainEdits(edits)
		}
	}
}

nonisolated extension ConversationConfig {
	var pendingKeychainEdits: KeychainPersistence.Edits {
		pendingSecretKey == .unchanged ? [:] : [keychainItem: pendingSecretKey]
	}

	mutating func acknowledgeKeychainEdits(_ edits: KeychainPersistence.Edits) {
		if edits[keychainItem] == pendingSecretKey {
			pendingSecretKey = .unchanged
		}
	}
}
