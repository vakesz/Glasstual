// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The rows the spotlight draws used to be an `NSArrayController` filter
/// predicate and a sort descriptor. Now they are a function, so they can be
/// read here rather than inferred from a running table.
@Suite("Channel spotlight search results")
struct ChannelSpotlightSearchResultsTests {
	private func candidate(name: String, sessionID: String, distance: Double) -> ChannelSpotlightSearchResult {
		ChannelSpotlightSearchResult(
			id: "\(sessionID)/\(name)",
			sessionID: sessionID,
			conversationName: name,
			networkName: "Example",
			distance: distance
		)
	}

	nonisolated struct Candidate: Sendable {
		let name: String
		let sessionID: String
		let distance: Double

		init(_ name: String, _ sessionID: String, _ distance: Double) {
			self.name = name
			self.sessionID = sessionID
			self.distance = distance
		}
	}

	struct Listing: Sendable, CustomTestStringConvertible {
		let testDescription: String
		let candidates: [Candidate]
		var restrictedSession: String?
		let shown: [String]
	}

	@Test("Weak matches are dropped, the rest are ordered best first and filtered by server", arguments: [
		Listing(
			testDescription: "a result that matches too weakly is not shown",
			candidates: [.init("#swift", "a", 0.9), .init("#nothing", "a", 0.49), .init("#borderline", "a", 0.5)],
			shown: ["#swift", "#borderline"]
		),
		Listing(
			testDescription: "results are ordered best first",
			candidates: [.init("#fair", "a", 0.6), .init("#best", "a", 0.95), .init("#good", "a", 0.8)],
			shown: ["#best", "#good", "#fair"]
		),
		Listing(
			testDescription: "equal matches keep the order they arrived in",
			candidates: [.init("#first", "a", 0.7), .init("#second", "a", 0.7), .init("#third", "a", 0.7)],
			shown: ["#first", "#second", "#third"]
		),
		Listing(
			testDescription: "restricting to a server keeps only its channels",
			candidates: [.init("#here", "alpha", 0.9), .init("#elsewhere", "beta", 0.95), .init("#also-here", "alpha", 0.7)],
			restrictedSession: "alpha",
			shown: ["#here", "#also-here"]
		),
		Listing(
			testDescription: "a server is matched without regard to case",
			candidates: [.init("#here", "AlPhA", 0.9)],
			restrictedSession: "alpha",
			shown: ["#here"]
		),
		Listing(
			testDescription: "no restriction shows every server",
			candidates: [.init("#alpha", "alpha", 0.9), .init("#beta", "beta", 0.8)],
			shown: ["#alpha", "#beta"]
		),
		Listing(
			testDescription: "restricting to an empty session shows nothing",
			candidates: [.init("#alpha", "alpha", 0.9), .init("#beta", "beta", 0.8)],
			restrictedSession: "",
			shown: []
		),
	])
	func displayedResults(_ listing: Listing) {
		let candidates = listing.candidates.map {
			candidate(name: $0.name, sessionID: $0.sessionID, distance: $0.distance)
		}

		#expect(
			ChannelSpotlightSearchResults.displayed(candidates, restrictedToSession: listing.restrictedSession)
				.map(\.conversationName) == listing.shown
		)
	}
}

/// The two lines a spotlight row draws, which are the result's own answers so
/// that they can be read here rather than out of a rendered row.
@Suite("Channel spotlight result presentation")
struct ChannelSpotlightResultPresentationTests {
	private func result(
		channel: String = "#swift",
		network: String = "Libera.Chat",
		highlights: Int = 0,
		unread: Int = 0
	) -> ChannelSpotlightSearchResult {
		ChannelSpotlightSearchResult(
			id: channel,
			sessionID: "session",
			conversationName: channel,
			networkName: network,
			highlightCount: highlights,
			unreadCount: unread
		)
	}

	@Test("A channel is titled by the network it is on, and by itself when it has none")
	func titleNamesTheNetworkOnlyWhenThereIsOne() {
		#expect(result().title == "#swift on Libera.Chat")
		/* The suffix used to be glued on unconditionally, so a channel with no
		 server read as "#swift on " with nothing after it. */
		#expect(result(network: "").title == "#swift")
	}

	@Test("A channel with nothing waiting says nothing")
	func quietChannelsHaveNoActivityLine() {
		#expect(result().activity == nil)
	}

	@Test("Only the counts that are not zero are named")
	func activityNamesWhatThereIsToCount() throws {
		let unreadOnly = try #require(result(unread: 4).activity)
		#expect(unreadOnly.contains("4"))
		#expect(unreadOnly.localizedCaseInsensitiveContains("highlight") == false)

		let highlightsOnly = try #require(result(highlights: 2).activity)
		#expect(highlightsOnly.localizedCaseInsensitiveContains("highlight"))
		#expect(highlightsOnly.localizedCaseInsensitiveContains("unread") == false)

		let both = try #require(result(highlights: 2, unread: 4).activity)
		#expect(both.localizedCaseInsensitiveContains("highlight"))
		#expect(both.localizedCaseInsensitiveContains("unread"))
	}

	@Test("Scoring a result against nothing leaves it unranked")
	func scoringAgainstAnEmptySearchIsZero() {
		#expect(result().scored(against: "").distance == 0)
		#expect(result().scored(against: "swift").distance > 0)
	}
}
