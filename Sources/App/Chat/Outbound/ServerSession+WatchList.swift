// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

private let watchListLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "WatchList"
)

/// How many nicknames one `MONITOR +`/`WATCH` command carries when the server
/// has not said otherwise. Small enough that no line approaches the byte limit
/// whatever the nicknames are.
private let watchListGroupSize = 8

extension ServerSession {
	/** Asks the server which of `nicknames` are online.

	 One parameter per nickname, over as many commands as the list needs: joined
	 into one they would be a single trailing parameter, and the server would
	 answer about a nickname called "alice bob carol". Each command opens its
	 own request, because each draws its own `RPL_ISON`. */
	func sendIson(forNicknames nicknames: [String], hideResponse: Bool = false) {
		guard isLoggedIn, nicknames.isEmpty == false else { return }

		for group in WireBatching.packTokens(
			nicknames,
			maximumCount: ProtocolLimits.maximumParameterCount,
			budget: outboundParameterBudget(forCommand: "ISON", fixedArguments: [])
		) {
			if hideResponse {
				requestedCommands.recordIsonRequestOpened(askingAbout: group)
			} else {
				requestedCommands.recordIsonRequestOpenedAsVisible()
			}

			send(.ison, arguments: group)
		}
	}

	/** Adds or removes `nicknames` on the server's presence list.

	 The server says in `MONITOR=`/`WATCH=` how many entries it keeps, and
	 answers everything past that with `ERR_MONLISTFULL`/`ERR_TOOMANYWATCH`.
	 Sending the tail anyway would spend the flood allowance on entries that
	 are never going to be accepted, so the list is cut here — with a line in
	 the log, since the user chose those names in the address book and nothing
	 else would say why the last of them are not tracked. */
	func modifyWatchList(byAdding adding: Bool, nicknames: [String]) {
		let accepted = adding ? watchListEntriesWithinServerCeiling(nicknames) : nicknames

		for group in WireBatching.packTokens(
			accepted,
			maximumCount: watchListGroupSize,
			budget: outboundParameterBudget(forCommand: "MONITOR", fixedArguments: ["+"])
		) {
			modifyWatchListGroup(byAdding: adding, nicknames: group)
		}
	}

	/// `nicknames` cut to what the server has room for, counting what is already
	/// tracked. An unadvertised limit is no limit.
	private func watchListEntriesWithinServerCeiling(_ nicknames: [String]) -> [String] {
		let ceiling = isCapabilityEnabled(.monitorCommand)
			? supportInfo.maximumMonitorEntries
			: supportInfo.maximumWatchEntries

		guard ceiling > 0 else {
			return nicknames
		}

		/* What the session believes the server already holds: the address book's
		 tracked nicknames and the open direct conversations, minus the ones this
		 call is about — `populateISONTrackedUsersList` records an addition before it
		 sends it, so counting those again would leave no room for them. */
		let pending = Set(nicknames.map(casefoldNickname))
		let held = Set(trackedUsers.trackedUsers.keys.map(casefoldNickname))
			.union(directPeerNicknames.map(casefoldNickname))
			.subtracting(pending)
		let room = max(Int(ceiling) - held.count, 0)

		guard nicknames.count > room else {
			return nicknames
		}

		watchListLogger.notice(
			"""
			Server tracks at most \(ceiling, privacy: .public) presence entries; \
			dropping \(nicknames.count - room, privacy: .public) of them
			"""
		)
		/* The user put these names in the address book, and nothing else in the
		 interface would ever say why the last of them stop being tracked. */
		printDebugInformation(
			toConsole: String(localized: .IRC.presenceListIsFull(nicknames.count - room, arg2: Int(clamping: ceiling)))
		)

		return Array(nicknames.prefix(room))
	}

	private func modifyWatchListGroup(byAdding adding: Bool, nicknames: [String]) {
		guard isLoggedIn, nicknames.isEmpty == false else { return }
		if isCapabilityEnabled(.monitorCommand) {
			send(.monitor, arguments: [adding ? "+" : "-", nicknames.joined(separator: ",")])
		} else if isCapabilityEnabled(.watchCommand) {
			/* One parameter per nickname. Joined into one, the group would be a
			 trailing parameter and go out as `WATCH :+alice +bob`, which the
			 server reads as a single name. */
			let modifier = adding ? "+" : "-"
			send(.watch, arguments: nicknames.map { modifier + $0 })
		}
	}
}
