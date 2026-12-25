// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** `draft/metadata-2`: the names, pictures and colours people set on the
 server, kept on the users and channels they describe.

 Only ``MetadataKey/profileKeys`` are stored, bounded per value, and only for users
 in the directory, the user and the channels the session is in. Everything is
 cleared on disconnect and on `CAP DEL`. Views hear about changes through
 ``SessionProfilesDidChange``, once per batch or after a short pause.

 A `SET` of one of the user's own keys is answered by a lone `761` or `766`;
 the stored value is the server's, never the one typed. Without labels, a
 `FAIL` is matched to the pending set for its key first and then to the oldest
 query of its kind; anything unmatched is printed the usual way. */
final class ProfileMetadata: ConnectionScoped {
	private(set) weak var host: (any MetadataHost)?
	private var state = MetadataSession()
	/// The queries waiting for their answer.
	let queries: MetadataQueries
	/// Paces retries and the refresh; tests step their own.
	var clock = TimerClock.continuous

	init(host: any MetadataHost) {
		self.host = host
		queries = MetadataQueries(host: host)
	}

	/// Keys the server confirmed subscribing to.
	var subscribed: Set<String> {
		state.subscribed
	}

	/// Keys asked for that the server has not answered yet, in the order sent.
	var requestedSubscription: [String] {
		state.requestedSubscription
	}

	/// The user's own values as the server holds them, by key.
	var ownWireValues: [String: String] {
		state.ownWireValues
	}

	/// Whether the server has said what it holds for the user.
	var ownProfileLoaded: Bool {
		state.ownProfileLoaded
	}

	// MARK: - Connection events

	/// The capability was acknowledged or withdrawn.
	func capabilityChanged(enabled: Bool) {
		guard let host else { return }

		guard enabled else {
			forgetProfiles(.everyone, on: host)
			resetState()
			return
		}

		if host.isLoggedIn == false, host.offeredMetadata.beforeConnect {
			subscribeToProfileKeys(on: host)
		}
	}

	/// The welcome arrived: subscribe before the join burst, so it carries values.
	func didReceiveWelcome() {
		guard let host, host.isCapabilityEnabled(.metadata), state.subscribed.isEmpty, state.requestedSubscription.isEmpty
		else { return }

		subscribeToProfileKeys(on: host)
	}

	/// The end of the message of the day closes the registration burst.
	func registrationBurstDidEnd() {
		guard let host else { return }
		markOwnProfileLoaded(on: host)
	}

	/// A channel was left: its profile and any sync it waits for go.
	func channelDidDeactivate(_ channel: Conversation) {
		channel.channelProfile = UserProfile()
		guard let host else { return }
		queries.cancelSync(for: host.casefoldNickname(channel.name))
	}

	func connectionDidReset() {
		let hadOwnProfile = state.ownWireValues.isEmpty == false
		resetState()

		guard let host else { return }
		let removed = host.removeProfiles(.endOfConnection)
		if hadOwnProfile || removed.nicknames.isEmpty == false {
			host.postProfilesDidChange(ProfileChanges(), isReset: true)
		}
	}

	func cancelScheduledWork() {
		state.stopTimers()
		queries.cancelScheduledWork()
	}

	private func resetState() {
		state.stopTimers()
		state = MetadataSession()
		queries.connectionDidReset()
	}

	/// The Show Server Profiles setting changed.
	func serverProfilesSettingDidChange() {
		guard let host, host.canSendMetadata else { return }

		if host.environment.settings.showsServerProfiles {
			subscribeToProfileKeys(on: host)
			for channel in host.activeChannelNames {
				queries.requestSync(for: channel)
			}
		} else {
			unsubscribeFromProfileKeys(on: host)
		}
	}

	// MARK: - Subscription

	/// Subscribes to the profile keys the server allows, in order of preference.
	private func subscribeToProfileKeys(on host: any MetadataHost) {
		guard host.isCapabilityEnabled(.metadata), host.environment.settings.showsServerProfiles else { return }

		var keys = MetadataKey.profileKeys.filter { state.subscribed.contains($0) == false }
		if let maximum = host.offeredMetadata.maximumSubscriptions {
			keys = Array(keys.prefix(max(0, maximum - state.subscribed.count)))
		}

		guard keys.isEmpty == false else { return }

		state.requestedSubscription = keys
		host.send(.metadata, arguments: ["*", MetadataSubcommand.sub.wireName] + keys)
	}

	/// Stops the subscription and forgets everyone else's profile.
	private func unsubscribeFromProfileKeys(on host: any MetadataHost) {
		let keys = MetadataKey.profileKeys.filter { state.subscribed.contains($0) }

		if keys.isEmpty == false, host.isCapabilityEnabled(.metadata) {
			host.send(.metadata, arguments: ["*", MetadataSubcommand.unsub.wireName] + keys)
		}
		state.requestedSubscription.removeAll()
		forgetProfiles(.everyoneElse, on: host)
	}

	// MARK: - Inbound

	/// `METADATA <target> <key> <visibility> [:<value>]`.
	func receive(_ message: Message) {
		guard let host, message.params.count >= 3 else { return }

		let target = message.params[0]
		let key = message.params[1]
		let value = message.params.count > 3 ? message.params[3] : nil

		queries.printEntry(target: target, key: key, visibility: message.params[2], value: value)
		store(value, forKey: key, target: target, on: host)
	}

	/// The numerics that answer metadata commands, apart from the WHOIS entry.
	func receiveNumeric(_ numeric: ServerNumeric, message: Message) {
		guard let host else { return }

		switch numeric {
		case .keyvalue:
			guard message.params.count >= 4 else { return }
			let value = message.params.count > 4 ? message.params[4] : ""
			queries.printEntry(
				target: message.params[1], key: message.params[2], visibility: message.params[3], value: value
			)
			resolveReply(target: message.params[1], key: message.params[2], value: value, on: host)
		case .keynotset:
			guard message.params.count >= 3 else { return }
			queries.printEntry(target: message.params[1], key: message.params[2], visibility: nil, value: nil)
			resolveReply(target: message.params[1], key: message.params[2], value: nil, on: host)
		case .metadatasubok:
			let keys = Self.keys(in: message)
			state.subscribed.formUnion(keys)
			state.requestedSubscription.removeAll { keys.contains($0) }
		case .metadataunsubok:
			state.subscribed.subtract(Self.keys(in: message))
		case .metadatasubs:
			queries.collectListedKeys(Self.keys(in: message))
		case .metadatasynclater:
			guard message.params.count >= 2 else { return }
			queries.postponeSync(
				for: message.params[1],
				retryAfter: message.params.count > 2 ? Int(message.params[2]) : nil,
				clock: clock
			)
		default:
			break
		}
	}

	/// A `metadata` or `metadata-subs` batch closed: its query is complete.
	func closeBatch(_ batch: MessageBatch) {
		guard let host else { return }

		if batch.kind == .metadataSubs {
			queries.completeListing { state.subscribed = $0 }
		} else if let target = batch.batchParameters?.first {
			let key = host.metadataTargetKey(target)
			queries.batchDidClose(for: key)
			if key == "*" {
				markOwnProfileLoaded(on: host)
			}
		}

		flushProfileChanges()
	}

	/// The keys a subscription numeric names, whether one per parameter or
	/// several in the trailing one.
	private static func keys(in message: Message) -> [String] {
		message.params.dropFirst().flatMap { $0.split(separator: " ").map(String.init) }
	}

	// MARK: - Profiles

	/// Stores a profile key for the user, a member of the directory or a channel.
	private func store(_ value: String?, forKey key: String, target: String, on host: any MetadataHost) {
		guard MetadataKey.profileKeys.contains(key) else { return }

		guard host.metadataTargetKey(target) == "*" else {
			noteProfilesChanged(host.applyProfileValue(value, forKey: key, to: target))
			return
		}

		let changed = state.ownWireValues[key] != value
		state.ownWireValues[key] = value
		host.applyProfileValue(value, forKey: key, to: "*")
		if changed {
			noteProfilesChanged(ProfileChanges(nicknames: [host.casefoldNickname(host.userNickname)]))
		}
	}

	/// Forgets profiles and says so once.
	private func forgetProfiles(_ removal: ProfileRemoval, on host: any MetadataHost) {
		let changes = host.removeProfiles(removal)
		guard changes.isEmpty == false else { return }
		host.postProfilesDidChange(changes, isReset: removal != .everyoneElse)
	}

	private func noteProfilesChanged(_ changes: ProfileChanges) {
		guard changes.isEmpty == false else { return }

		state.changes.formUnion(changes)

		guard state.refreshTimer?.isActive != true else { return }

		state.refreshTimer = SessionTimer.once(after: MetadataSession.refreshDelay, clock: clock) { [weak self] in
			self?.flushProfileChanges()
		}
	}

	private func flushProfileChanges() {
		state.refreshTimer?.stop()

		let changes = state.changes
		guard changes.isEmpty == false else { return }

		state.changes = ProfileChanges()
		host?.postProfilesDidChange(changes, isReset: false)
	}

	/** The server has said what it holds for the user. A profile the user chose
	 for this server earlier is set again where the server's copy differs. */
	private func markOwnProfileLoaded(on host: any MetadataHost) {
		guard state.ownProfileLoaded == false, host.isCapabilityEnabled(.metadata) else { return }

		state.ownProfileLoaded = true
		/* What shows the user's own profile can start editing now. */
		state.changes.nicknames.insert(host.casefoldNickname(host.userNickname))
		flushProfileChanges()

		guard let preference = host.profilePreference else { return }

		for key in MetadataKey.profileKeys where preference[key] != state.ownWireValues[key] {
			guard preference[key] != nil || MetadataKey.keysRemovedWhenForgotten.contains(key) else { continue }
			setOwnValue(preference[key], forKey: key, remembering: false, observer: nil)
		}
	}

	// MARK: - The user's own keys

	/** Sets one of the user's own keys, or removes it for `nil`, and remembers
	 the choice in the server's configuration, so it is set again on the next
	 connect.

	 A set the server rate-limited is retried by itself; a newer value replaces
	 the queued one and keeps its timer. `observer` hears each wait as well as
	 the outcome. */
	func setOwnValue(
		_ value: String?,
		forKey key: String,
		observer: (@MainActor (MetadataSetOutcome) -> Void)? = nil
	) {
		setOwnValue(value, forKey: key, remembering: true, observer: observer)
	}

	private func setOwnValue(
		_ value: String?,
		forKey key: String,
		remembering: Bool,
		observer: (@MainActor (MetadataSetOutcome) -> Void)?
	) {
		if let refusal = refusalToSend {
			observer?(.failed(refusal))
			return
		}
		guard let host else { return }

		if remembering {
			var preference = host.profilePreference ?? ServerProfilePreference()
			preference[key] = value
			host.profilePreference = preference
		}

		if var pending = state.pendingSets[key], pending.isAwaitingReply == false {
			pending.value = value
			pending.observer = observer ?? pending.observer
			state.pendingSets[key] = pending
			return
		}

		state.pendingSets[key] = PendingMetadataSet(value: value, observer: observer)
		writeSet(key: key, value: value, on: host)
	}

	/// Removes every key the user set, and remembers the profile as empty.
	func clearOwnValues(completion: (@MainActor (MetadataFailure?) -> Void)? = nil) {
		if let refusal = refusalToSend {
			completion?(refusal)
			return
		}

		host?.profilePreference = ServerProfilePreference()
		queries.send(.clear, target: "*", printsOutput: false, completion: completion)
	}

	/// Why a change to the user's own profile cannot go out now, if it cannot.
	private var refusalToSend: MetadataFailure? {
		guard let host else { return .notConnected }
		guard host.isCapabilityEnabled(.metadata) else { return .unsupported }
		return host.canSendMetadata ? nil : .notConnected
	}

	private func writeSet(key: String, value: String?, on host: any MetadataHost) {
		var arguments = ["*", MetadataSubcommand.set.wireName, key]
		if let value {
			arguments.append(value)
		}
		state.pendingSets[key]?.isAwaitingReply = true
		state.setOrder.removeAll { $0 == key }
		state.setOrder.append(key)
		host.send(.metadata, arguments: arguments)
	}

	/// A `761` or `766`: it may answer a set of the user's own key.
	private func resolveReply(target: String, key: String, value: String?, on host: any MetadataHost) {
		if host.metadataTargetKey(target) == "*", state.pendingSets[key]?.isAwaitingReply == true {
			finishSet(key: key, outcome: .stored(value))
		}
		store(value, forKey: key, target: target, on: host)
	}

	private func finishSet(key: String, outcome: MetadataSetOutcome) {
		guard let pending = state.pendingSets.removeValue(forKey: key) else { return }
		pending.retryTimer?.stop()
		state.setOrder.removeAll { $0 == key }
		pending.observer?(outcome)
	}

	// MARK: - Failures

	/// A `FAIL METADATA`. Reports whether it was consumed.
	func receiveFailure(_ message: Message) -> Bool {
		guard let host, message.remoteCommand == .fail, message.params.count >= 3,
		      RemoteCommand(wireName: message.params[0]) == .metadata,
		      let code = MetadataReplyCode(rawValue: message.params[1])
		else { return false }

		let context = Array(message.params.dropFirst(2).dropLast())

		switch code {
		case .keyInvalid:
			return receiveKeyRefusal(key: context.first, failure: .keyInvalid, droppingSubscription: true)
		case .keyNoPermission:
			return receiveKeyRefusal(key: context.dropFirst().first, failure: .keyNoPermission, droppingSubscription: false)
		case .keyNotSet:
			guard let key = context.dropFirst().first, state.pendingSets[key]?.value == nil,
			      state.pendingSets[key]?.isAwaitingReply == true
			else { return false }
			finishSet(key: key, outcome: .stored(nil))
			store(nil, forKey: key, target: "*", on: host)
			return true
		case .limitReached:
			return failOldestSet(.limitReached(maximumKeys: host.offeredMetadata.maximumKeys))
		case .valueInvalid:
			return failOldestSet(.valueInvalid(maximumBytes: host.offeredMetadata.maximumValueBytes))
		case .rateLimited:
			guard context.count >= 2 else { return false }
			return receiveRateLimit(key: context[1], retryAfter: context.count > 2 ? Int(context[2]) : nil)
		case .tooManySubscriptions:
			guard let key = context.first, let index = state.requestedSubscription.firstIndex(of: key) else {
				return false
			}
			state.requestedSubscription.removeSubrange(index...)
			return true
		case .invalidTarget:
			guard let target = context.first else { return false }
			let key = host.metadataTargetKey(target)
			queries.cancelSync(for: key)
			queries.complete(for: key, failure: .invalidTarget)
			return true
		case .subcommandInvalid:
			return queries.refuseOldest(.subcommandInvalid)
		}
	}

	private func failOldestSet(_ failure: MetadataFailure) -> Bool {
		guard let key = state.setOrder.first else { return false }
		finishSet(key: key, outcome: .failed(failure))
		return true
	}

	private func receiveKeyRefusal(key: String?, failure: MetadataFailure, droppingSubscription: Bool) -> Bool {
		guard let key else { return false }

		/* A set is something the user just asked for, so it is the likelier
		 owner of a refusal naming its key than a subscription. */
		if state.pendingSets[key]?.isAwaitingReply == true {
			finishSet(key: key, outcome: .failed(failure))
			return true
		}

		if state.requestedSubscription.contains(key) {
			/* A key without permission is still subscribed; an invalid one is not. */
			if droppingSubscription {
				state.requestedSubscription.removeAll { $0 == key }
				return true
			}
			return false
		}

		return queries.printRefusal(ofKey: key, failure: failure)
	}

	/** `RATE_LIMITED`: the set goes again after the server's delay, or after
	 5, 10, 20 and 40 seconds when it named none, and fails after that. */
	private func receiveRateLimit(key: String, retryAfter: Int?) -> Bool {
		guard var pending = state.pendingSets[key] else { return false }

		pending.attempts += 1
		state.setOrder.removeAll { $0 == key }

		guard pending.attempts <= MetadataSession.maximumRateLimitAttempts else {
			finishSet(key: key, outcome: .failed(.rateLimitExhausted))
			return true
		}

		let delay = retryAfter.map { min(max($0, 1), 300) } ?? 5 << (pending.attempts - 1)
		pending.isAwaitingReply = false
		pending.retryTimer?.stop()
		pending.retryTimer = SessionTimer.once(after: TimeInterval(delay), clock: clock) { [weak self] in
			guard let self, let host, let latest = state.pendingSets[key], latest.isAwaitingReply == false else { return }
			writeSet(key: key, value: latest.value, on: host)
		}
		state.pendingSets[key] = pending
		pending.observer?(.rateLimited(retryAfter: delay))

		return true
	}
}
