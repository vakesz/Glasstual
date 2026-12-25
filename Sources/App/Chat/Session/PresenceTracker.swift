// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

private let watchListLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "WatchList"
)

/// How many nicknames one `MONITOR +`/`WATCH` command carries when the server
/// has not said otherwise. Small enough that no line approaches the byte limit
/// whatever the nicknames are.
private let watchListGroupSize = 8

/** Who is online among the people the address book tracks and the peers of the
 open direct conversations.

 Where the server keeps a presence list (`MONITOR`, `WATCH`) they are put on it.
 Elsewhere they are polled with `ISON`, whose replies carry no identifier and
 are matched to ``requests`` by their order. */
final class PresenceTracker: ConnectionScoped {
	private weak var host: (any PresenceHost)?
	/// The ISON and WHO commands waiting for their answers, oldest first.
	let requests: SessionRequestedCommands
	/// The WHO requests that tell who is away.
	let who: WhoPoller

	private let tracked = AddressBookUserTrackingContainer()
	private lazy var pollTimer = SessionTimer { [weak self] _ in self?.poll() }
	/// Builds the list of tracked people a little after registration.
	private var startTimer: SessionTimer?
	/// The first ISON reply after registration reports who is there, not who arrived.
	private var isFirstReply = false
	/// The tracked people MONITOR has answered about on this connection, folded.
	private var monitorReported: Set<String> = []

	init(host: any PresenceHost & WhoPollingHost) {
		self.host = host
		requests = SessionRequestedCommands()
		who = WhoPoller(host: host, requests: requests)
	}

	/// Every tracked nickname, as added, against whether that person is known
	/// to be online.
	var trackedUsers: [String: Bool] {
		tracked.trackedUsers
	}

	func status(ofUser nickname: String) -> AddressBookUserTrackingStatus {
		tracked.status(ofUser: nickname)
	}

	/// Whether the server is asked over and over who is online or away.
	var isPolling: Bool {
		pollTimer.isActive || who.isPolling
	}

	// MARK: - Connection events

	/** Registration is complete.

	 Direct peers are presumed present until a MONITOR reply or the ISON poll
	 says otherwise; activating their conversations is what asks the server for
	 their history. */
	func didReceiveWelcome() {
		guard let host else { return }
		isFirstReply = true
		for directConversation in host.conversationList where directConversation.isDirect {
			applyPresence(true, to: directConversation)
		}
	}

	/// Starts tracking the people in the address book once the join burst had
	/// time to pass.
	func scheduleTracking() {
		startTimer?.stop()
		startTimer = SessionTimer.once(after: 10) { [weak self] in
			self?.updateTracking()
		}
	}

	func cancelScheduledTracking() {
		startTimer?.stop()
		startTimer = nil
	}

	/// The server folds nicknames differently now.
	func caseMappingDidChange(to caseMapping: ISupportCaseMapping) {
		tracked.caseMapping = caseMapping
	}

	func connectionDidReset() {
		isFirstReply = false
		monitorReported.removeAll()
		who.restart()
	}

	func cancelScheduledWork() {
		pollTimer.stop()
		who.stopPolling()
		cancelScheduledTracking()
	}

	/// Forgets who is tracked. What the server holds is its own to forget.
	func forgetTrackedUsers() {
		tracked.clearTrackedUsers()
	}

	// MARK: - Tracked people

	/// Brings what is tracked in line with the address book.
	func updateTracking() {
		guard let host, host.isLoggedIn else { return }

		var additions: [String] = []
		var removals: [String] = []
		let previousNicknames = Array(tracked.trackedUsers.keys)
		var currentNicknames: [String] = []

		for entry in host.addressBookEntries where entry.trackUserActivity {
			guard let nickname = entry.trackingNickname else { continue }

			if tracked.status(ofUser: nickname) != .unknown {
				currentNicknames.append(nickname)
				continue
			}

			additions.append(nickname)
			tracked.addTrackedUser(canonical: nickname)
		}

		/* Folded the way the server folds nicknames: `caseInsensitiveCompare`
		 is Unicode folding, under which `nick[home]` and `nick{home}` are two
		 people and the tracked one is dropped from the watch list. */
		let foldedCurrentNicknames = Set(currentNicknames.map(host.casefoldNickname))
		for nickname in previousNicknames
			where foldedCurrentNicknames.contains(host.casefoldNickname(nickname)) == false
		{
			removals.append(nickname)
			tracked.removeTrackedUser(canonical: nickname)
			monitorReported.remove(host.casefoldNickname(nickname))
		}

		modifyWatchList(byAdding: true, nicknames: additions)
		modifyWatchList(byAdding: false, nicknames: removals)
		watchDirectPeers()
		startPolling()
	}

	func setTracked(_ nickname: String, status: AddressBookUserTrackingStatus, notify: Bool) {
		tracked.status(ofTrackedNickname: nickname, changedTo: status)

		if notify, let text = Self.notificationText(for: nickname, status: status) {
			host?.notifyTrackedPresence(of: nickname, text: text)
		}
	}

	/** Takes in what MONITOR says about a tracked person.

	 It answers an addition the way it reports a change, so the first report
	 says who is there and only a later, different one is news. */
	func receiveMonitorReport(about nickname: String, isOnline: Bool) {
		guard let host else { return }
		let isFirstReport = monitorReported.insert(host.casefoldNickname(nickname)).inserted
		let wasOnline = tracked.status(ofUser: nickname) == .available
		guard isFirstReport || wasOnline != isOnline else { return }
		let status: AddressBookUserTrackingStatus = if isFirstReport {
			isOnline ? .available : .notAvailable
		} else {
			isOnline ? .signedOn : .signedOff
		}
		setTracked(nickname, status: status, notify: isFirstReport == false)
	}

	private static func notificationText(
		for nickname: String,
		status: AddressBookUserTrackingStatus
	) -> String? {
		switch status {
		case .signedOn: String(localized: .ChatNotifications.bodyUserNowAvailable(nickname))
		case .signedOff: String(localized: .ChatNotifications.bodyUserNoLongerAvailable(nickname))
		case .available: String(localized: .ChatNotifications.bodyUserAvailable(nickname))
		default: nil
		}
	}

	/// Takes in a JOIN, QUIT or NICK of the person `entry` tracks, where the
	/// server does not report presence by itself.
	func updateStatus(for entry: AddressBookEntry, message: Message) {
		guard let host, host.supportsAdvancedTracking == false else { return }

		/* A hostmask that also matches an ignore or mute rule comes back as the
		 merged `.mixed` entry, which carries no tracked nickname. */
		guard let entry = AddressBookLookupPolicy.userTrackingEntry(in: entry) else { return }

		let trackingStatus = tracked.status(of: entry)
		guard trackingStatus != .unknown, let senderNickname = message.senderNickname else { return }

		/* The entry's own nickname, not the sender's. A NICK is reported twice —
		 once for the entry the old nickname matched and once for the entry the
		 new one does — and both carry the same sender, who is the person under
		 their *old* name. Recording the second transition against that name
		 signed the wrong entry on and left the one renamed into unchanged. */
		let nickname = entry.trackingNickname ?? senderNickname
		let isAvailable = trackingStatus == .available
		switch message.command.uppercased() {
		case "JOIN" where isAvailable == false:
			setTracked(nickname, status: .signedOn, notify: true)
		case "QUIT" where isAvailable:
			setTracked(nickname, status: .signedOff, notify: true)
		case "NICK":
			setTracked(nickname, status: isAvailable ? .signedOff : .signedOn, notify: true)
		default:
			break
		}
	}

	/** Records what `extended-monitor` says about a monitored nickname.

	 With the capability the server sends `AWAY`, `ACCOUNT` and `CHGHOST` for the
	 people on the monitor list even when they share no channel with the
	 session. Such a line proves the person is online, and an `AWAY` also says
	 which way they are leaning, so the address-book tracker follows both. It is
	 the tracker's own state and nothing more: the notification a sign-on raises
	 is the monitor reply's to send, so none is sent from here.

	 Only a nickname the address book is tracking is recorded. The channel-wide
	 handlers have already updated a user the session knows; this is for the
	 monitored person they cannot reach.

	 - Parameter away: `true` or `false` for an `AWAY` line, `nil` for a line
	   that says nothing about presence of that kind. */
	func recordMonitoredActivity(of nickname: String, away: Bool?) {
		guard let host, host.isCapabilityEnabled(.extendedMonitor), host.isCapabilityEnabled(.monitorCommand),
		      host.nicknameIsMyself(nickname) == false,
		      tracked.status(ofUser: nickname) != .unknown
		else {
			return
		}

		if tracked.status(ofUser: nickname) != .available {
			setTracked(nickname, status: .available, notify: false)
		}

		if let away {
			setTracked(nickname, status: away ? .away : .notAway, notify: false)
		}
	}
}

// MARK: - Direct conversation peers

extension PresenceTracker {
	/// The people the open direct conversations are with. The sidebar draws each
	/// of them in the colour of its peer's presence, so that presence is worth
	/// asking for.
	private func directPeerNicknames(on host: any PresenceHost) -> [String] {
		host.conversationList.filter(\.isDirect).map(\.name)
	}

	/// Has the server report every direct peer signing on and off, where it can.
	func watchDirectPeers() {
		guard let host else { return }
		modifyWatchList(byAdding: true, nicknames: directPeerNicknames(on: host))
	}

	/// Has the server report the peer signing on and off, where it can. With
	/// neither MONITOR nor WATCH this sends nothing, and the ISON poll — which
	/// already covers every direct conversation — is what the row follows
	/// instead.
	func trackDirectPeer(_ nickname: String) {
		modifyWatchList(byAdding: true, nicknames: [nickname])
	}

	/// The address book may track the same person; that entry keeps its place.
	func stopTrackingDirectPeer(_ nickname: String) {
		guard let host, host.findUserTrackingAddressBookEntry(forNickname: nickname) == nil else { return }
		modifyWatchList(byAdding: false, nicknames: [nickname])
	}

	/// Applies a presence report to the direct conversation with that peer, if
	/// one is open.
	func applyPresence(_ isOnline: Bool, toDirectWith nickname: String) {
		guard let direct = host?.findConversation(nickname), direct.isDirect else { return }
		applyPresence(isOnline, to: direct)
	}

	/// The one place a direct conversation follows its peer on and off line,
	/// whichever source reported it: MONITOR, WATCH, ISON, a QUIT, a message
	/// arriving, or login. Address-book tracking is a separate concern with its
	/// own notifications; this only recolours the row.
	func applyPresence(_ isOnline: Bool, to direct: Conversation) {
		guard direct.isActive != isOnline else { return }
		if isOnline {
			direct.activate()
		} else {
			direct.deactivate()
		}
		host?.environment.output?.sidebarNeedsRefresh()
	}
}

// MARK: - ISON

extension PresenceTracker {
	private func startPolling() {
		guard pollTimer.isActive == false else { return }
		pollTimer.start(30, repeats: true)
		who.startPolling()
		/* The timer sleeps a full interval before its first fire, and login has
		 just marked every direct conversation active. Ask now, so a peer who is
		 offline is not drawn as present for the next thirty seconds. */
		poll()
	}

	/** Polls ISON for the tracked nicknames and the direct conversation peers.

	 Only where the server has neither MONITOR nor WATCH: with either, the
	 address book and every direct conversation are already on the server's list,
	 which reports each change as it happens, and a poll on top only re-derived
	 the same presence thirty seconds late. */
	func poll() {
		guard let host, host.isLoggedIn, host.isBrokenIRCdKnownAsTwitch == false,
		      host.supportsAdvancedTracking == false else { return }
		/* ISON replies have no request identifier. Let a full poll settle before
		 another begins; when one reply never arrives, expiring that whole sweep
		 avoids assigning the next reply to the wrong nicknames. */
		if requests.hasOpenHiddenIsonRequest {
			requests.discardHiddenIsonRequests()
			return
		}

		let nicknames = Array(tracked.trackedUsers.keys) + directPeerNicknames(on: host)
		sendIson(forNicknames: nicknames, hideResponse: true)
	}

	/** Asks the server which of `nicknames` are online.

	 One parameter per nickname, over as many commands as the list needs: joined
	 into one they would be a single trailing parameter, and the server would
	 answer about a nickname called "alice bob carol". Each command opens its
	 own request, because each draws its own `RPL_ISON`. */
	func sendIson(forNicknames nicknames: [String], hideResponse: Bool = false) {
		guard let host, host.isLoggedIn, nicknames.isEmpty == false else { return }

		for group in WireBatching.packTokens(
			nicknames,
			maximumCount: ProtocolLimits.maximumParameterCount,
			budget: host.outboundParameterBudget(forCommand: "ISON", fixedArguments: [])
		) {
			if hideResponse {
				requests.recordIsonRequestOpened(askingAbout: group)
			} else {
				requests.recordIsonRequestOpenedAsVisible()
			}

			host.send(.ison, arguments: group)
		}
	}

	/** Reconciles presence with one `RPL_ISON`. Reports whether it answers a
	 command the user typed, which changes nothing here and is the caller's to
	 print.

	 The reply names who is online among the nicknames its own command asked
	 about, and says nothing about anyone else: a poll longer than one command
	 draws one reply per command. Only those nicknames are reconciled. */
	func receiveIsonReply(_ message: Message) -> Bool {
		guard let host else { return false }
		let visible = requests.visibleIsonRequest
		let asked = Set(requests.recordIsonRequestClosed().map(host.casefoldNickname))
		guard visible == false else { return true }

		let online = LineParser.wireTokens(in: message.sequence)
		let followed = host.supportsAdvancedTracking ? [:] : tracked.trackedUsers
		let foldedOnline = Set(online.map(host.casefoldNickname))
		for (nickname, previousValue) in followed where asked.contains(host.casefoldNickname(nickname)) {
			let isOnline = foldedOnline.contains(host.casefoldNickname(nickname))
			let status: AddressBookUserTrackingStatus = if previousValue, !isOnline, !isFirstReply {
				.signedOff
			} else if !previousValue, isOnline {
				isFirstReply ? .available : .signedOn
			} else {
				.unknown
			}
			if status != .unknown {
				setTracked(nickname, status: status, notify: true)
			}
		}
		/* The first poll is every command it sent, not just the first reply. */
		if requests.hasOpenIsonRequest == false {
			isFirstReply = false
		}
		for directConversation in host.conversationList where directConversation.isDirect {
			let foldedName = host.casefoldNickname(directConversation.name)
			guard asked.contains(foldedName) else { continue }
			applyPresence(foldedOnline.contains(foldedName), to: directConversation)
		}
		return false
	}
}

// MARK: - The server's presence list

extension PresenceTracker {
	/** Adds or removes `nicknames` on the server's presence list.

	 The server says in `MONITOR=`/`WATCH=` how many entries it keeps, and
	 answers everything past that with `ERR_MONLISTFULL`/`ERR_TOOMANYWATCH`.
	 Sending the tail anyway would spend the flood allowance on entries that
	 are never going to be accepted, so the list is cut here — with a line in
	 the log, since the user chose those names in the address book and nothing
	 else would say why the last of them are not tracked. */
	func modifyWatchList(byAdding adding: Bool, nicknames: [String]) {
		guard let host else { return }
		let accepted = adding ? entriesWithinServerCeiling(nicknames, on: host) : nicknames

		for group in WireBatching.packTokens(
			accepted,
			maximumCount: watchListGroupSize,
			budget: host.outboundParameterBudget(forCommand: "MONITOR", fixedArguments: ["+"])
		) {
			sendWatchListGroup(group, adding: adding, on: host)
		}
	}

	/// `nicknames` cut to what the server has room for, counting what is already
	/// tracked. An unadvertised limit is no limit.
	private func entriesWithinServerCeiling(_ nicknames: [String], on host: any PresenceHost) -> [String] {
		let ceiling = host.isCapabilityEnabled(.monitorCommand)
			? host.supportInfo.maximumMonitorEntries
			: host.supportInfo.maximumWatchEntries

		guard ceiling > 0 else {
			return nicknames
		}

		/* What the session believes the server already holds: the address book's
		 tracked nicknames and the open direct conversations, minus the ones this
		 call is about — ``updateTracking()`` records an addition before it
		 sends it, so counting those again would leave no room for them. */
		let pending = Set(nicknames.map(host.casefoldNickname))
		let held = Set(tracked.trackedUsers.keys.map(host.casefoldNickname))
			.union(directPeerNicknames(on: host).map(host.casefoldNickname))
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
		host.printDebugInformation(
			toConsole: String(localized: .IRC.presenceListIsFull(nicknames.count - room, arg2: Int(clamping: ceiling)))
		)

		return Array(nicknames.prefix(room))
	}

	private func sendWatchListGroup(_ nicknames: [String], adding: Bool, on host: any PresenceHost) {
		guard host.isLoggedIn, nicknames.isEmpty == false else { return }
		if host.isCapabilityEnabled(.monitorCommand) {
			host.send(.monitor, arguments: [adding ? "+" : "-", nicknames.joined(separator: ",")])
		} else if host.isCapabilityEnabled(.watchCommand) {
			/* One parameter per nickname. Joined into one, the group would be a
			 trailing parameter and go out as `WATCH :+alice +bob`, which the
			 server reads as a single name. */
			let modifier = adding ? "+" : "-"
			host.send(.watch, arguments: nicknames.map { modifier + $0 })
		}
	}
}
