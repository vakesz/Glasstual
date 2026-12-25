// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** How many CTCP queries get an answer, and how quickly.

 A reply is a `NOTICE` the session sends on its own, so a channel full of
 `VERSION` queries — or one scripted sender — turns into as many outgoing lines
 as the flood-control queue will hold, and the server kills the connection for
 excess flood. The per-sender ceiling stops one person doing it; the overall
 one stops a channel's worth of people doing it together.

 The counts are timestamps rather than a running total so that the window
 slides: a sender who asked five times a minute ago is answered again now. */
public nonisolated struct CTCPReplyThrottle: Sendable {
	/// How long a reply is remembered for.
	static let window: TimeInterval = 60
	/// Replies one sender gets inside the window.
	static let perSenderLimit = 5
	/// Replies everyone together gets inside the window.
	static let overallLimit = 30
	/** Senders remembered at once.

	 The dictionary is keyed by a nickname the network chooses, so it is
	 bounded: a flood from ten thousand names would otherwise be a flood of
	 dictionary entries. Past the ceiling the least recently heard from is
	 dropped, which at worst forgives an old sender one reply.

	 Larger than `overallLimit` on purpose: the overall ceiling is what a flood
	 runs into first, and entries have to outlive it for the per-sender count to
	 mean anything. */
	static let maximumTrackedSenders = 128

	private var replyTimesBySender: [String: [Date]] = [:]

	public nonisolated init() {
		// Starts with no senders remembered.
	}

	/// Whether `sender` may be answered now, counting the reply if so.
	public mutating func recordReply(to sender: String, at now: Date) -> Bool {
		expire(before: now.addingTimeInterval(-Self.window))

		let senderCount = replyTimesBySender[sender]?.count ?? 0
		let overallCount = replyTimesBySender.values.reduce(0) { $0 + $1.count }

		guard senderCount < Self.perSenderLimit, overallCount < Self.overallLimit else {
			return false
		}

		replyTimesBySender[sender, default: []].append(now)
		evictOldestSenderIfNeeded()

		return true
	}

	private mutating func expire(before cutoff: Date) {
		for (sender, times) in replyTimesBySender {
			let recent = times.filter { $0 > cutoff }

			if recent.isEmpty {
				replyTimesBySender.removeValue(forKey: sender)
			} else {
				replyTimesBySender[sender] = recent
			}
		}
	}

	private mutating func evictOldestSenderIfNeeded() {
		guard replyTimesBySender.count > Self.maximumTrackedSenders else {
			return
		}

		let oldest = replyTimesBySender.min { first, second in
			(first.value.last ?? .distantPast) < (second.value.last ?? .distantPast)
		}

		guard let oldest else { return }

		replyTimesBySender.removeValue(forKey: oldest.key)
	}
}
