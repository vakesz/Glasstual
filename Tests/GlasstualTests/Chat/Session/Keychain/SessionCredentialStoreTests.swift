// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Security
import Testing

@MainActor
@Suite("Session credential store")
struct SessionCredentialStoreTests {
	private let keychain = KeychainWriteRecorder()
	private let credentials: SessionCredentialStore
	private let first = KeychainItem.channelSecretKey("first")
	private let second = KeychainItem.channelSecretKey("second")

	init() {
		let persistence = keychain.persistence
		credentials = SessionCredentialStore { persistence }
	}

	@Test("Pending edits replace what was read")
	func editsReplaceStoredSecrets() {
		credentials.install(
			KeychainSecrets(values: [first: "stored", second: "stored"]),
			items: [first, second],
			applying: [first: .set("edited"), second: .unchanged]
		)

		#expect(credentials.password(for: first) == "edited")
		#expect(credentials.password(for: second) == "stored")
	}

	@Test("Installing replaces the secrets of the connection before")
	func installingReplacesEarlierSecrets() {
		credentials.install(KeychainSecrets(values: [first: "old"]), items: [first], applying: [:])
		credentials.install(KeychainSecrets(values: [second: "new"]), items: [second], applying: [:])

		#expect(!credentials.hasResolved(first))
		#expect(credentials.password(for: first) == nil)
		#expect(credentials.password(for: second) == "new")
	}

	@Test("An item with nothing stored is a resolved absence")
	func absentItemIsResolved() {
		credentials.install(KeychainSecrets(), items: [first], applying: [:])

		#expect(credentials.hasResolved(first))
		#expect(credentials.password(for: first) == nil)
	}

	@Test("A saved clear remains a resolved absence")
	func clearedCredentialDoesNotFallBack() {
		credentials.install(KeychainSecrets(values: [first: "old"]), items: [first], applying: [:])
		credentials.apply([first: .cleared])

		#expect(credentials.hasResolved(first))
		#expect(credentials.password(for: first) == nil)

		credentials.forget()

		#expect(!credentials.hasResolved(first))
	}

	@Test("An item that could not be read is unresolved until an edit supplies it")
	func unreadableItemStaysUnresolved() {
		credentials.install(
			KeychainSecrets(failures: [first: errSecInteractionNotAllowed]),
			items: [first],
			applying: [first: .unchanged]
		)

		#expect(!credentials.hasResolved(first))

		credentials.apply([first: .set("typed")])

		#expect(credentials.hasResolved(first))
		#expect(credentials.password(for: first) == "typed")
	}

	@Test("Forgetting drops the decisions made about the connection")
	func forgettingResetsConnectionDecisions() {
		credentials.withholdsAccountCredentials = true
		credentials.reportedWithheldCredentials = true

		credentials.forget()

		#expect(!credentials.withholdsAccountCredentials)
		#expect(!credentials.reportedWithheldCredentials)
	}

	@Test("Edits go to the injected keychain and are acknowledged once stored")
	func editsReachTheInjectedKeychain() async {
		var acknowledged: [KeychainPersistence.Edits] = []

		credentials.persist([first: .set("typed")]) { acknowledged.append($0) }

		#expect(await keychain.finishedBatches() == [[first: .set("typed")]])
		#expect(acknowledged == [[first: .set("typed")]])
	}

	@Test("A retired item outlives the connection's secrets and is deleted once")
	func retiredItemsAreDeletedOnce() async {
		credentials.install(KeychainSecrets(values: [first: "live"]), items: [first], applying: [:])
		credentials.retire(first)

		#expect(credentials.password(for: first) == "live")

		credentials.forget()
		credentials.deleteRetired()
		credentials.deleteRetired()

		#expect(await keychain.finishedBatches() == [[first: .cleared]])
	}
}
