// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// The pure transitions behind `CAP REQ` planning, `ACK`/`NAK` answers,
/// multi-line listings and advertisements.
@MainActor
@Suite("Capability negotiation state")
struct CapabilityNegotiationStateTests {
	// MARK: - Request planning

	@Test("planRequests sends batched groups first, then alone singles, marking every name outstanding")
	func planRequestsPartitionsAndMarks() {
		var state = CapabilityNegotiationState()
		state.requestAlone("sasl")
		state.requestAlone("away-notify")

		let groups = state.planRequests(eligible: ["sasl", "multi-prefix", "away-notify", "server-time"])

		#expect(groups == [["multi-prefix", "server-time"], ["sasl"], ["away-notify"]])
		#expect(state.outstandingRequests == ["sasl", "multi-prefix", "away-notify", "server-time"])
	}

	@Test("planRequests keeps eligible order within the batched groups")
	func planRequestsPreservesOrder() {
		var state = CapabilityNegotiationState()

		let groups = state.planRequests(eligible: ["server-time", "multi-prefix"])

		#expect(groups == [["server-time", "multi-prefix"]])
		#expect(state.outstandingRequests == ["server-time", "multi-prefix"])
	}

	// MARK: - Answers

	@Test("A NAK of a group asks each name alone instead of refusing it")
	func groupNakRequestsAlone() {
		var state = CapabilityNegotiationState()
		state.noteRequested("multi-prefix")
		state.noteRequested("server-time")

		let steps = state.answer("multi-prefix server-time", accepted: false)

		#expect(steps == [.requestedAlone(name: "multi-prefix"), .requestedAlone(name: "server-time")])
		#expect(state.soloRequestNames == ["multi-prefix", "server-time"])
		#expect(state.refusedNames.isEmpty)
		#expect(state.outstandingRequests.isEmpty)
	}

	@Test("A NAK of a name already recorded to go alone refuses it, even within a group")
	func groupNakRefusesAlreadyAloneName() {
		var state = CapabilityNegotiationState()
		state.requestAlone("multi-prefix")
		state.noteRequested("multi-prefix")
		state.noteRequested("server-time")

		let steps = state.answer("multi-prefix server-time", accepted: false)

		#expect(steps == [.refused(name: "multi-prefix"), .requestedAlone(name: "server-time")])
		#expect(state.soloRequestNames == ["multi-prefix", "server-time"])
		#expect(state.refusedNames == ["multi-prefix"])
		#expect(state.outstandingRequests.isEmpty)
	}

	@Test("A repeated name in a refused group is requested alone once, then refused")
	func repeatedNameInGroupNakIsRefusedSecondTime() {
		var state = CapabilityNegotiationState()
		state.noteRequested("sasl")

		let steps = state.answer("sasl sasl", accepted: false)

		#expect(steps == [.requestedAlone(name: "sasl"), .refused(name: "sasl")])
		#expect(state.soloRequestNames == ["sasl"])
		#expect(state.refusedNames == ["sasl"])
		#expect(state.outstandingRequests.isEmpty)
	}

	@Test("A NAK of a single name refuses it")
	func singleNakRefuses() {
		var state = CapabilityNegotiationState()
		state.noteRequested("away-notify")

		let steps = state.answer("away-notify", accepted: false)

		#expect(steps == [.refused(name: "away-notify")])
		#expect(state.refusedNames == ["away-notify"])
		#expect(state.soloRequestNames.isEmpty)
		#expect(state.outstandingRequests.isEmpty)
	}

	@Test("An ACK reports each token for the session to toggle, negated ones flagged")
	func acknowledgementReportsTokens() {
		var state = CapabilityNegotiationState()
		state.noteRequested("multi-prefix")
		state.noteRequested("sasl")

		let steps = state.answer("multi-prefix sasl=PLAIN", accepted: true)

		#expect(steps == [
			.acknowledged(token: "multi-prefix", name: "multi-prefix", negated: false),
			.acknowledged(token: "sasl=PLAIN", name: "sasl", negated: false),
		])
		#expect(state.outstandingRequests.isEmpty)
		#expect(state.acknowledgedNames.isEmpty)
	}

	@Test("A negated ACK token is flagged so the session refuses its name after toggling")
	func negatedAcknowledgementIsFlagged() {
		var state = CapabilityNegotiationState()
		state.noteRequested("multi-prefix")

		let steps = state.answer("-multi-prefix", accepted: true)

		#expect(steps == [.acknowledged(token: "-multi-prefix", name: "multi-prefix", negated: true)])
		#expect(state.outstandingRequests.isEmpty)
		// The refusal is the session's, applied after the toggle.
		#expect(state.refusedNames.isEmpty)
	}

	// MARK: - Listings

	@Test("A listing line with more to come collects without finishing")
	func listingCollectsWhileMoreToCome() {
		var state = CapabilityNegotiationState()

		let outcome = state.offerListing(["multi-prefix": []], moreToCome: true)

		#expect(outcome == .collecting)
		#expect(state.isCollectingList)
		#expect(state.offeredCapabilities == ["multi-prefix": []])
	}

	@Test("The final listing line completes with everything offered so far")
	func listingCompletesWithAccumulatedOffer() {
		var state = CapabilityNegotiationState()
		_ = state.offerListing(["multi-prefix": []], moreToCome: true)

		let outcome = state.offerListing(["server-time": []], moreToCome: false)

		#expect(outcome == .complete(["multi-prefix": [], "server-time": []]))
		#expect(state.isCollectingList == false)
		#expect(state.offeredCapabilities == ["multi-prefix": [], "server-time": []])
	}

	@Test("A new listing clears the offer the last one finished with")
	func newListingClearsPreviousOffer() {
		var state = CapabilityNegotiationState()
		_ = state.offerListing(["multi-prefix": []], moreToCome: false)

		let outcome = state.offerListing(["away-notify": []], moreToCome: false)

		#expect(outcome == .complete(["away-notify": []]))
		#expect(state.offeredCapabilities == ["away-notify": []])
	}

	@Test("A listing past the ceiling is discarded whole")
	func listingPastCeilingIsDiscarded() {
		var state = CapabilityNegotiationState()
		let parsed = Dictionary(
			uniqueKeysWithValues: (0 ... CapabilityNegotiationState.maximumOfferedCapabilities)
				.map { ("capability-\($0)", [String]()) }
		)

		let outcome = state.offerListing(parsed, moreToCome: false)

		#expect(outcome == .discarded)
		#expect(state.offeredCapabilities.isEmpty)
		#expect(state.isCollectingList == false)
	}

	// MARK: - Advertisements

	@Test("mergeAdvertisement updates offered names at the ceiling but skips new ones")
	func advertisementHonoursCeiling() {
		var state = CapabilityNegotiationState()
		for index in 0 ..< CapabilityNegotiationState.maximumOfferedCapabilities {
			state.offer("capability-\(index)", values: [])
		}

		let merged = state.mergeAdvertisement(["capability-0": ["updated"], "brand-new": []])

		#expect(merged.offered.count == CapabilityNegotiationState.maximumOfferedCapabilities)
		#expect(merged.offered["capability-0"] == ["updated"])
		#expect(merged.offered["brand-new"] == nil)
		#expect(state.offeredCapabilities["capability-0"] == ["updated"])
	}

	@Test("mergeAdvertisement captures a SASL change with its previous mechanisms")
	func advertisementCapturesSASLChange() throws {
		var state = CapabilityNegotiationState()
		state.offer("sasl", values: ["PLAIN"])

		let merged = state.mergeAdvertisement(["sasl": ["EXTERNAL", "PLAIN"]])

		let change = try #require(merged.saslChange)
		#expect(change.from == ["PLAIN"])
		#expect(change.to == ["EXTERNAL", "PLAIN"])
		#expect(merged.offered["sasl"] == ["EXTERNAL", "PLAIN"])
	}

	@Test("mergeAdvertisement reports no SASL change when sasl is skipped at the ceiling")
	func advertisementSkippedSASLReportsNoChange() {
		var state = CapabilityNegotiationState()
		for index in 0 ..< CapabilityNegotiationState.maximumOfferedCapabilities {
			state.offer("capability-\(index)", values: [])
		}

		let merged = state.mergeAdvertisement(["sasl": ["PLAIN"]])

		#expect(merged.saslChange == nil)
		#expect(merged.offered["sasl"] == nil)
		#expect(state.offeredCapabilities["sasl"] == nil)
	}

	@Test("mergeAdvertisement reports no SASL change when the advertisement carries no sasl")
	func advertisementWithoutSASLReportsNoChange() {
		var state = CapabilityNegotiationState()
		state.offer("sasl", values: ["PLAIN"])

		let merged = state.mergeAdvertisement(["multi-prefix": []])

		#expect(merged.saslChange == nil)
		#expect(merged.offered["sasl"] == ["PLAIN"])
		#expect(merged.offered["multi-prefix"] == [])
	}
}
