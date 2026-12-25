// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// A query whose answer arrives in a batch, kept in the order it was sent so a
/// reply without a label can be matched to the oldest one for its target.
struct MetadataQuery {
	let subcommand: MetadataSubcommand
	/// The target as the session compares it: `*` for the user, casefolded otherwise.
	let target: String
	/// Whether `/metadata` asked, so the entries are printed.
	let printsOutput: Bool
	var printedEntries = 0
	/// The keys a `SUBS` listing collected.
	var listedKeys: [String] = []
	/// Told when the batch closes, with the failure if the server refused.
	var completion: (@MainActor (MetadataFailure?) -> Void)?
}

/// A target the server asked to synchronize later.
struct MetadataSyncRetry {
	var attempts = 0
	var timer: SessionTimer?
}

/** The metadata queries waiting for their answer, and the targets whose answer
 the server postponed.

 Queries are answered in a `metadata` batch named after their target. A target
 passed as `key` is one ``MetadataHost/metadataTargetKey(_:)`` returned. */
final class MetadataQueries: ConnectionScoped {
	static let capacity = 64
	static let maximumSyncAttempts = 6

	private weak var host: (any MetadataHost)?
	private(set) var pending: [MetadataQuery] = []
	private(set) var syncRetries: [String: MetadataSyncRetry] = [:]

	init(host: any MetadataHost) {
		self.host = host
	}

	func connectionDidReset() {
		cancelScheduledWork()
		pending.removeAll()
		syncRetries.removeAll()
	}

	private func cancelScheduledWork() {
		for retry in syncRetries.values {
			retry.timer?.stop()
		}
	}

	// MARK: - Sending

	/// Sends a query whose answer arrives in a batch for `target`.
	func send(
		_ subcommand: MetadataSubcommand,
		target: String,
		arguments: [String] = [],
		printsOutput: Bool,
		completion: (@MainActor (MetadataFailure?) -> Void)? = nil
	) {
		guard let host else {
			completion?(.notConnected)
			return
		}

		let evicted = pending.count >= Self.capacity ? pending.removeFirst() : nil
		pending.append(MetadataQuery(
			subcommand: subcommand,
			target: subcommand == .subs ? "*" : host.metadataTargetKey(target),
			printsOutput: printsOutput,
			completion: completion
		))
		if printsOutput {
			host.printDebugInformation(toConsole: String(localized: .Metadata.queryHeader(target, subcommand.wireName)))
		}
		host.send(.metadata, arguments: [target, subcommand.wireName] + arguments)

		/* The query pushed out of the table still owes its caller an answer. It
		 comes last because the caller may start another query from it. */
		evicted?.completion?(.rateLimitExhausted)
	}

	/// Asks for everything a target holds, as the server's sync answer.
	func requestSync(for target: String) {
		send(.sync, target: target, printsOutput: false)
	}

	// MARK: - Answers

	/// Completes the oldest query for `key`, apart from a `SUBS` listing.
	func complete(for key: String, failure: MetadataFailure?) {
		guard let index = pending.firstIndex(where: { $0.target == key && $0.subcommand != .subs }) else { return }

		let query = pending.remove(at: index)
		if query.printsOutput, query.printedEntries == 0, failure == nil {
			host?.printDebugInformation(toConsole: String(localized: .Metadata.noMetadata))
		}
		if let failure, query.printsOutput {
			host?.printDebugInformation(toConsole: failure.localizedDescription)
		}
		query.completion?(failure)
	}

	/// The batch for `key` closed. A sync the server postponed again meanwhile
	/// keeps its retry.
	func batchDidClose(for key: String) {
		complete(for: key, failure: nil)
		if syncRetries[key]?.timer?.isActive != true {
			syncRetries.removeValue(forKey: key)
		}
	}

	/// Refuses the oldest query. Reports whether there was one.
	func refuseOldest(_ failure: MetadataFailure) -> Bool {
		guard let query = pending.first else { return false }
		complete(for: query.target, failure: failure)
		return true
	}

	/// Collects the keys one line of a `SUBS` listing names.
	func collectListedKeys(_ keys: [String]) {
		guard let index = pending.firstIndex(where: { $0.subcommand == .subs }) else { return }
		pending[index].listedKeys.append(contentsOf: keys)
	}

	/// Ends a `SUBS` listing, if one was asked for. `subscribe` takes the listed
	/// keys before the query prints them and reports its completion.
	func completeListing(subscribe: (Set<String>) -> Void) {
		guard let index = pending.firstIndex(where: { $0.subcommand == .subs }) else { return }

		let query = pending.remove(at: index)
		let keys = query.listedKeys.sorted()
		subscribe(Set(keys))
		if query.printsOutput {
			host?.printDebugInformation(toConsole: keys.isEmpty
				? String(localized: .Metadata.noSubscriptions)
				: String(localized: .Metadata.subscriptions(keys.joined(separator: ", "))))
		}
		query.completion?(nil)
	}

	/// Prints one entry of a query `/metadata` is waiting on.
	func printEntry(target: String, key: String, visibility: String?, value: String?) {
		guard let host else { return }

		let targetKey = host.metadataTargetKey(target)
		guard let index = pending.firstIndex(where: { $0.target == targetKey && $0.printsOutput }) else { return }

		pending[index].printedEntries += 1
		host.printDebugInformation(toConsole: MetadataEntryText.line(key: key, visibility: visibility, value: value))
	}

	/// Prints that the server refused `key` to the oldest query `/metadata` is
	/// waiting on. Reports whether there was one.
	func printRefusal(ofKey key: String, failure: MetadataFailure) -> Bool {
		guard let index = pending.firstIndex(where: \.printsOutput) else { return false }

		pending[index].printedEntries += 1
		host?.printDebugInformation(toConsole: String(localized: .Metadata.keyRefused(
			ControlCharacterDisposition.singleLine(key), failure.localizedDescription
		)))
		return true
	}

	// MARK: - Postponed sync

	/** `774`: the server will answer for `target` later. The wait is what it
	 asked for, at least one second and at most five minutes; one that answers
	 an earlier retry doubles the floor, and the sixth gives up. */
	func postponeSync(for target: String, retryAfter: Int?, clock: TimerClock) {
		guard let host else { return }

		let key = host.metadataTargetKey(target)
		var retry = syncRetries[key] ?? MetadataSyncRetry()
		retry.attempts += 1
		retry.timer?.stop()
		if let query = pending.first(where: { $0.target == key }), query.printsOutput {
			host.printDebugInformation(toConsole: String(localized: .Metadata.syncLater(target)))
			pending.removeAll { $0.target == key && $0.subcommand == query.subcommand }
		} else {
			complete(for: key, failure: nil)
		}

		guard retry.attempts <= Self.maximumSyncAttempts else {
			syncRetries.removeValue(forKey: key)
			host.printDebugInformation(toConsole: String(localized: .Metadata.syncGaveUp(target)))
			return
		}

		let floor = retry.attempts > 1 ? 5 << (retry.attempts - 1) : 1
		let delay = min(max(retryAfter ?? 5, floor), 300)
		retry.timer = SessionTimer.once(after: TimeInterval(delay), clock: clock) { [weak self] in
			guard let self, self.host?.canSendMetadata == true else { return }
			requestSync(for: target)
		}
		syncRetries[key] = retry
	}

	/// Drops the postponed sync for `key`.
	func cancelSync(for key: String) {
		syncRetries.removeValue(forKey: key)?.timer?.stop()
	}
}

/// One metadata entry as `/metadata` and `/whois` print it.
enum MetadataEntryText {
	private static let maximumValueLength = 300

	/// `key = value`, sanitized and cut, with a visibility other than `*`.
	static func line(key: String, visibility: String?, value: String?) -> String {
		let safeKey = ControlCharacterDisposition.singleLine(key)

		guard let value else {
			return String(localized: .Metadata.keyNotSet(safeKey))
		}

		var line = ControlCharacterDisposition.singleLine((value as NSString).stripIRCEffects)
		if line.count > maximumValueLength {
			line = String(line.prefix(maximumValueLength)) + "…"
		}

		if let visibility, visibility != "*" {
			return String(localized: .Metadata.keyValueRestricted(
				safeKey, line, ControlCharacterDisposition.singleLine(visibility)
			))
		}

		return String(localized: .Metadata.keyValue(safeKey, line))
	}
}
