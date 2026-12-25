// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

enum UserTrackingWhoBatchPolicy {
	static let timerInterval: TimeInterval = 120
	/// One tick covers the starting position in the conversation list plus four
	/// more, so a long list is walked over several ticks.
	static let maximumConversationOffset = 4
	static let maximumInitialChannelSize: UInt = 5000
	static let maximumTotalChannelSize: UInt = 2000

	static func indexRange(startingAt requestedStart: Int, conversationCount: Int) -> ClosedRange<Int>? {
		guard conversationCount > 0 else { return nil }

		let start = requestedStart < conversationCount ? requestedStart : 0
		let end = min(start + maximumConversationOffset, conversationCount - 1)
		return start ... end
	}
}

/** Asks channels who is in them: once when their members are known, and over
 and over where the server does not report who is away by itself.

 What is waited for is in the queue it shares with ``PresenceTracker``. */
final class WhoPoller {
	private weak var host: (any WhoPollingHost)?
	private let requests: SessionRequestedCommands
	/// Where the next batch starts in the conversation list.
	private var nextConversationIndex: UInt = 0
	private lazy var timer = SessionTimer { [weak self] _ in self?.poll() }

	init(host: any WhoPollingHost, requests: SessionRequestedCommands) {
		self.host = host
		self.requests = requests
	}

	var isPolling: Bool {
		timer.isActive
	}

	func startPolling() {
		timer.startIfIdle(UserTrackingWhoBatchPolicy.timerInterval, repeats: true)
	}

	func stopPolling() {
		timer.stop()
	}

	/// Starts the walk over the channels from the first one again.
	func restart() {
		nextConversationIndex = 0
	}

	func poll(now: Date = .now) {
		guard let host, host.isLoggedIn, host.isBrokenIRCdKnownAsTwitch == false else { return }
		/* A `315` names its WHO target, so a delayed initial request can remain
		 open and still pair with its terminator. Only a timer sweep that missed a
		 full interval is stale enough to retire before the next one begins. */
		requests.discardExpiredHiddenWhoSweepRequests(
			now: now,
			after: UserTrackingWhoBatchPolicy.timerInterval
		)
		sweep(host.conversationList, sentAt: now, on: host)
	}

	/** A channel's first WHO goes out as soon as its members are known.

	 It is the reply that carries who was already away when the channel was
	 joined; away-notify only reports changes from then on. Left to the timer,
	 that first request waited for a two-minute tick that starts ten seconds
	 after login and takes five channels at a time. */
	func sendInitialRequest(to channel: Conversation) {
		guard let host, host.isLoggedIn, host.isBrokenIRCdKnownAsTwitch == false,
		      channel.isActive, channel.isChannel, channel.sentInitialWhoRequest == false,
		      host.sendsWhoRequestsToChannels,
		      UInt(channel.numberOfMembers) <= UserTrackingWhoBatchPolicy.maximumInitialChannelSize
		else { return }
		channel.sentInitialWhoRequest = true
		send(toChannelNamed: channel.name, hideResponse: true)
	}

	private func sweep(_ conversations: [Conversation], sentAt: Date, on host: any WhoPollingHost) {
		guard let range = UserTrackingWhoBatchPolicy.indexRange(
			startingAt: Int(nextConversationIndex),
			conversationCount: conversations.count
		) else { return }

		var endIndex = range.upperBound
		var totalMemberCount: UInt = 0
		var channelsToQuery: [Conversation] = []

		for index in range {
			let channel = conversations[index]
			guard channel.isActive, channel.isChannel else { continue }

			/* The flag means the initial member-state WHO went out, so only a
			 selection that goes on to send may set it: committed before the
			 guards below, `Send WHO Command Requests to Channels` enabled
			 mid-session left every already-seen channel marked as having
			 answered — and a channel too large for the initial WHO marked
			 identically — neither ever receiving one. */
			let isInitialQuery = channel.sentInitialWhoRequest == false

			guard host.sendsWhoRequestsToChannels else { continue }

			let memberCount = UInt(channel.numberOfMembers)
			if isInitialQuery {
				guard memberCount <= UserTrackingWhoBatchPolicy.maximumInitialChannelSize else { continue }
			} else {
				guard host.isCapabilityEnabled(.awayNotify) == false,
				      memberCount <= host.environment.settings.trackUserAwayStatusMaximumChannelSize
				else { continue }
			}

			if isInitialQuery {
				channel.sentInitialWhoRequest = true
			}

			channelsToQuery.append(channel)
			totalMemberCount += memberCount

			if totalMemberCount > UserTrackingWhoBatchPolicy.maximumTotalChannelSize {
				endIndex = index
				break
			}
		}

		nextConversationIndex = UInt(endIndex + 1)

		for channel in channelsToQuery {
			send(toChannelNamed: channel.name, hideResponse: true, expiresWithNextSweep: true, sentAt: sentAt)
		}
	}

	func send(
		toChannelNamed channelName: String,
		hideResponse: Bool = false,
		expiresWithNextSweep: Bool = false,
		sentAt: Date = .now
	) {
		guard let host, host.isLoggedIn, channelName.isEmpty == false else { return }
		let target = host.supportInfo.casefoldString(channelName)
		if hideResponse {
			requests.recordWhoRequestOpened(for: target, sentAt: sentAt, expiresWithNextSweep: expiresWithNextSweep)
		} else {
			requests.recordWhoRequestOpenedAsVisible(for: target)
		}
		if host.supportInfo.whoxSupported {
			host.send(.who, arguments: [channelName, "%tcuhnfar,\(ServerQuirks.whoxToken)"])
		} else {
			host.send(.who, arguments: [channelName])
		}
	}
}
