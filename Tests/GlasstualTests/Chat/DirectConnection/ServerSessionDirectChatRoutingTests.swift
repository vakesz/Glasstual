// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a session does with a DCC CHAT offer before any prompt is made.
@MainActor
@Suite("Direct chat offer routing")
struct ServerSessionDirectChatRoutingTests {
	/// A routable address (93.123.215.98), so only the throttle and the
	/// pending-request check decide the outcome.
	private static let activeOffer = "CHAT chat 1568397154 5000"

	@Test("An offer that does not parse is reported and creates no conversation", arguments: [
		"CHAT chat invalid 5000",
		"CHAT chat 3232235777 0",
		// A port and a token together answer a passive chat offer, which this
		// client never makes.
		"CHAT chat 1568397154 5000 T9",
		"garbage",
	])
	func unparseableOfferPrintsInvalidRequest(text: String) throws {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true
		let conversationsBefore = session.conversationList.count

		session.receivedDCCChatQuery("alice", text: text)

		#expect(session.printedLines.count == 1)
		let line = try #require(session.printedLines.firstObject as? [String: Any])
		#expect(line["messageBody"] as? String == String(localized: .IRC.glasstualHasReceivedADccRequest("alice")))
		#expect((line["lineType"] as? NSNumber)?.uintValue == ChatLineKind.dccFileTransfer.rawValue)
		#expect(session.dccDecisions.isEmpty)
		#expect(session.directChatConversation(forNickname: "alice") == nil)
		#expect(session.conversationList.count == conversationsBefore)
	}

	@Test("A failed chat says why in words, never with the name of an error type", arguments: [
		DCCTransferError.connectTimeout, .stalled, .closedByPeer, .noOpenPort, .badParameter,
		.interfaceUnavailable("utun4"), .rejectedPeerAddress, .oversizedTransfer, .fileUnreadable, .fileUnwritable,
		.storageFull, .network("Host is down"),
	])
	func closedNotice(error: DCCTransferError) {
		let notice = DirectChatPolicy.closedNotice(peer: "alice", error: error)
		#expect(notice.contains("alice"))
		#expect(notice.contains("DCCTransferError") == false)

		let named: LocalizedStringResource? = switch error {
		case .connectTimeout: .IRC.directChatFailedNoAnswer("alice")
		case .noOpenPort: .IRC.directChatFailedNoPort("alice")
		case .interfaceUnavailable: .IRC.directChatFailedInterface("alice", "utun4")
		case .network: .IRC.directChatWithClosed("alice", "Host is down")
		default: nil
		}
		#expect(notice == String(localized: named ?? .IRC.directChatDccChatWithClosed("alice")))
	}

	@Test("Invalid offers share the throttle, so a flood of them cannot fill the console")
	func invalidOffersAreThrottled() {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true

		for _ in 0 ..< DCCOfferThrottle.perSenderLimit + 2 {
			session.receivedDCCChatQuery("alice", text: "garbage")
		}

		#expect(session.printedLines.count == DCCOfferThrottle.perSenderLimit)
	}

	@Test("One sender gets its budget of unsolicited offers and no more, whatever the nickname's case")
	func perSenderThrottle() {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true
		let budget = DCCOfferThrottle.perSenderLimit

		for index in 0 ..< budget {
			session.receivedDCCChatQuery(index.isMultiple(of: 2) ? "alice" : "ALICE", text: Self.activeOffer)
		}

		#expect(session.dccDecisions.decisions.count == budget)
		let printedBefore = session.printedLines.count

		session.receivedDCCChatQuery("alice", text: Self.activeOffer)
		session.receivedDCCChatQuery("Alice", text: Self.activeOffer)

		#expect(session.dccDecisions.decisions.count == budget)
		#expect(session.printedLines.count == printedBefore)
	}

	@Test("Everyone together gets the overall budget of unsolicited offers")
	func overallThrottle() {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true
		let overall = DCCOfferThrottle.overallLimit
		let perSender = DCCOfferThrottle.perSenderLimit
		var admitted = 0
		var sender = 0

		while admitted < overall {
			let count = min(perSender, overall - admitted)
			for _ in 0 ..< count {
				session.receivedDCCChatQuery("peer\(sender)", text: Self.activeOffer)
			}
			admitted += count
			sender += 1
		}

		#expect(session.dccDecisions.decisions.count == overall)

		session.receivedDCCChatQuery("newcomer", text: Self.activeOffer)

		#expect(session.dccDecisions.decisions.count == overall)
	}

	/// A passive offer: accepting it would listen and answer whoever holds the
	/// sender's nickname, which is what a stale answer must not do.
	private static let passiveOffer = "CHAT chat 0 0 T12"

	@Test("Accepting an offer after the connection that carried it was replaced does nothing")
	func staleAcceptanceIsIgnored() async throws {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true
		session.markAsLoggedIn()
		session.receivedDCCChatQuery("alice", text: Self.passiveOffer)
		try await Eventually.until("the question") { session.recordedOutput.presentedAlertCompletions.isEmpty == false }
		let completion = try #require(session.recordedOutput.presentedAlertCompletions.first)

		// A reconnect starts a new startup, and the session is logged in again.
		session.startup = StartupState()
		completion(AlertOutcome(response: .default, isSuppressed: false))
		try await Eventually.until("the answer") { session.dccDecisions.isEmpty }

		#expect(session.directChatConversation(forNickname: "alice") == nil)
	}

	@Test("Declining an offer still says so after a reconnect")
	func staleDeclinePrintsTheDeclinedLine() async throws {
		let session = TestServerSession()
		session.recordedOutput.answersManually = true
		session.markAsLoggedIn()
		session.receivedDCCChatQuery("alice", text: Self.passiveOffer)
		try await Eventually.until("the question") { session.recordedOutput.presentedAlertCompletions.isEmpty == false }
		let completion = try #require(session.recordedOutput.presentedAlertCompletions.first)
		session.startup = StartupState()
		let printedBefore = session.printedLines.count

		completion(AlertOutcome(response: .alternate, isSuppressed: false))
		try await Eventually.until("the answer") { session.dccDecisions.isEmpty }

		#expect(session.printedLines.count == printedBefore + 1)
		let line = try #require(session.printedLines.lastObject as? [String: Any])
		#expect(line["messageBody"] as? String == String(localized: .IRC.declinedDirectChatRequest("alice")))
		#expect(session.directChatConversation(forNickname: "alice") == nil)
	}
}
