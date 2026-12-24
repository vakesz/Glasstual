// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The ceiling on inline previews: how many may be in flight, how many may be
 kept, and how many bytes they may hold — per view and for the process.

 A reservation is taken before a download starts, narrowed to what the decoded
 preview actually holds once it is resident, and released when the line that
 drew it goes.

 Every loader shares these places, so requests that find none free wait here,
 in the order they were made. A view at its own limit keeps only its own
 requests waiting. */
@MainActor
final class InlineImageBudget {
	/// A request that has no place yet. `start` gets its identifier.
	private struct WaitingRequest {
		let identifier: UUID
		let view: String
		let bytes: Int
		let start: @MainActor (UUID) -> Void
	}

	/// How many requests may wait. Past this they are refused.
	static let maximumWaitingRequests = 512

	private struct Reservation {
		let view: String
		var bytes: Int
		var active = true
	}

	private let maximumRequests: Int
	private let maximumViewRequests: Int
	private let maximumBytes: Int
	private let maximumViewBytes: Int
	private let maximumEntries: Int
	private let maximumViewEntries: Int
	private var reservations: [UUID: Reservation] = [:]
	/// In the order the requests were made.
	private var waiting: [WaitingRequest] = []

	init(
		maximumRequests: Int = 4, maximumViewRequests: Int = 2,
		maximumBytes: Int = 768 * 1024 * 1024, maximumViewBytes: Int = 384 * 1024 * 1024,
		maximumEntries: Int = 128, maximumViewEntries: Int = 32
	) {
		self.maximumRequests = maximumRequests
		self.maximumViewRequests = maximumViewRequests
		self.maximumBytes = maximumBytes
		self.maximumViewBytes = maximumViewBytes
		self.maximumEntries = maximumEntries
		self.maximumViewEntries = maximumViewEntries
	}

	var entryCount: Int {
		reservations.count
	}

	var activeCount: Int {
		reservations.values.filter(\.active).count
	}

	var reservedByteCount: Int {
		reservations.values.reduce(0) { $0 + $1.bytes }
	}

	/// How many requests wait for a place.
	var waitingCount: Int {
		waiting.count
	}

	/** Asks for a place for `view`, and runs `start` once there is one: before
	 this returns when a place is free, otherwise when one becomes free.

	 `nil` for a size no place could ever hold, and when too many requests wait
	 already. Any other request holds its identifier until it is released,
	 whether or not it has started. */
	func request(view: String, bytes: Int?, start: @escaping @MainActor (UUID) -> Void) -> UUID? {
		guard let bytes, bytes > 0, bytes <= maximumBytes, bytes <= maximumViewBytes,
		      waiting.count < Self.maximumWaitingRequests
		else { return nil }
		let identifier = UUID()
		waiting.append(WaitingRequest(identifier: identifier, view: view, bytes: bytes, start: start))
		startWaiting()
		return identifier
	}

	/// Narrows a reservation to what its finished preview holds, which frees
	/// its place among the requests in flight.
	func retain(_ identifier: UUID, bytes: Int) {
		guard var reservation = reservations[identifier] else { return }
		reservation.bytes = min(reservation.bytes, max(0, bytes))
		reservation.active = false
		reservations[identifier] = reservation
		startWaiting()
	}

	/// Gives a place back, or gives up a request that never got one.
	func release(_ identifier: UUID) {
		if reservations.removeValue(forKey: identifier) != nil {
			startWaiting()
		} else {
			waiting.removeAll { $0.identifier == identifier }
		}
	}

	/** Starts the waiting requests there is room for, oldest first, passing over
	 the ones their view has no room for.

	 `start` may come back here through ``release(_:)`` or ``request(view:bytes:start:)``,
	 so a request leaves the queue and holds its place before it is started, and
	 the walk begins again after each. */
	private func startWaiting() {
		var index = 0
		while index < waiting.count, reservations.count < maximumEntries, activeCount < maximumRequests {
			let next = waiting[index]
			guard hasRoom(for: next) else {
				index += 1
				continue
			}
			waiting.remove(at: index)
			reservations[next.identifier] = Reservation(view: next.view, bytes: next.bytes)
			next.start(next.identifier)
			index = 0
		}
	}

	private func hasRoom(for request: WaitingRequest) -> Bool {
		let local = reservations.values.filter { $0.view == request.view }
		return local.count < maximumViewEntries && local.count(where: \.active) < maximumViewRequests
			&& reservedByteCount <= maximumBytes - request.bytes
			&& local.reduce(0) { $0 + $1.bytes } <= maximumViewBytes - request.bytes
	}
}
