// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Check semantic selection in the host language, then wording with an explicit
/// resource language. Changing process-wide AppleLanguages races other suites.
func expectLocalizedCopy(_ actual: String?, _ resource: LocalizedStringResource, _ english: String) throws {
	let actual = try #require(actual)
	#expect(actual == String(localized: resource))
	var englishResource = resource
	englishResource.locale = Locale(identifier: "en_US")
	#expect(String(localized: englishResource) == english)
}

@MainActor
@Suite("Migrated feature copy")
struct FeatureLocalizationTests {
	@Test("Transfer phases are worded for their direction, and moving bytes have no fixed text")
	func fileTransferPhases() throws {
		try expectLocalizedCopy(FileTransferPhase.stopped.notice(role: .receiveDialing, peerNickname: "Alice"),
		                        .FileTransfer.transferFromIsStopped("Alice"),
		                        "Transfer from Alice has not started. Choose Accept to begin.")
		try expectLocalizedCopy(FileTransferPhase.stopped.notice(role: .sendListening, peerNickname: "Alice"),
		                        .FileTransfer.transferToIsStopped("Alice"),
		                        "Transfer to Alice has not started. Choose Start Transfer to begin.")
		for role in [FileTransferRole.sendListening, .sendReverse] {
			try expectLocalizedCopy(
				FileTransferPhase.negotiating(.waitingForPeer).notice(role: role, peerNickname: "Alice"),
				.FileTransfer.transferToIsReadyWaiting("Alice"), "Waiting for Alice to accept."
			)
		}
		for role in [FileTransferRole.sendListening, .receiveDialing] {
			try expectLocalizedCopy(
				FileTransferPhase.negotiating(.preparing).notice(role: role, peerNickname: "Alice"),
				.FileTransfer.preparingTheTransfer, "Preparing the transfer…"
			)
			#expect(FileTransferPhase.transferring.notice(role: role, peerNickname: "Alice") == nil)
		}
	}

	@Test("Transfer progress fills positional placeholders in the declared order")
	func fileTransferProgressPreservesPositionalPlaceholderContracts() throws {
		try expectLocalizedCopy(FileTransferDirection.incoming.progressNotice(
			processedSize: "1 MB", totalSize: "4 MB", speed: "2 MB",
			peerNickname: "Alice", timeRemaining: "2 seconds"
		), .FileTransfer.ofSReceivedFromRemaining("1 MB", "4 MB", "2 MB", "Alice", "2 seconds"),
		"1 MB of 4 MB (2 MB/s) received from Alice — 2 seconds remaining")
		try expectLocalizedCopy(FileTransferDirection.outgoing.progressNotice(
			processedSize: "1 MB", totalSize: "4 MB", speed: "2 MB",
			peerNickname: "Alice", timeRemaining: nil
		), .FileTransfer.ofSSent("1 MB", "4 MB", "2 MB", "Alice"),
		"1 MB of 4 MB (2 MB/s) sent to Alice")
	}
}
