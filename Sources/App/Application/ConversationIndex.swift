// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppIntents
import CocoaExtensions
import CoreSpotlight
import Foundation
import os

/** Owns what this process has put in the Spotlight index.

 Callers hand over `Sendable` entries; the actor works out what changed and
 writes only that. An actor does not serialize calls across suspension points,
 so every operation runs after the previous one has finished: each reads its
 bookkeeping only once the earlier write has landed.
 A failed write leaves the remembered state alone, so the next call retries. */
actor ConversationIndex {
	private static let logger = Logger(subsystem: LogSubsystem.current, category: "ConversationIndex")

	private let writer: any ConversationIndexWriting
	private var indexed: [String: ConversationIndexEntry] = [:]
	/// Whether this launch has reconciled with what an earlier launch left behind.
	private var hasReplacedStaleItems = false
	/// Whether the index is known to hold nothing of ours, so another delete would do nothing.
	private var isKnownEmpty = false
	/// The most recently queued operation, which the next one waits for.
	private var tail: Task<Void, Never>?

	init(writer: some ConversationIndexWriting = CoreSpotlightIndexWriter()) {
		self.writer = writer
	}

	/// Brings the index to exactly `entries`.
	func apply(_ entries: [ConversationIndexEntry]) async {
		await serialized { await self.performApply(entries) }
	}

	/// Deletes everything this app has indexed, for when the setting is turned off.
	func removeAll() async {
		await serialized { await self.performRemoveAll() }
	}

	private func serialized(_ work: @escaping @Sendable () async -> Void) async {
		let previous = tail
		let task = Task {
			await previous?.value
			await work()
		}
		tail = task
		await task.value
		if tail == task {
			tail = nil
		}
	}

	private func performApply(_ entries: [ConversationIndexEntry]) async {
		do {
			if hasReplacedStaleItems == false {
				try await writer.deleteAll()
				indexed = [:]
				hasReplacedStaleItems = true
				isKnownEmpty = true
			}

			let changes = ConversationIndexPlan.changes(from: indexed, to: entries)
			guard changes.isEmpty == false else { return }

			if changes.deletions.isEmpty == false {
				try await writer.delete(ids: changes.deletions)
			}
			if changes.upserts.isEmpty == false {
				// A failed upsert may still have landed in part.
				isKnownEmpty = false
				try await writer.upsert(changes.upserts)
			}
			indexed = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
		} catch {
			Self.logger.error("Spotlight index update failed: \(error.localizedDescription, privacy: .public)")
		}
	}

	private func performRemoveAll() async {
		guard isKnownEmpty == false else { return }
		do {
			try await writer.deleteAll()
			indexed = [:]
			hasReplacedStaleItems = true
			isKnownEmpty = true
		} catch {
			Self.logger.error("Spotlight index removal failed: \(error.localizedDescription, privacy: .public)")
		}
	}
}

/** One thing Spotlight is told about: a server or a conversation, by name.

 Nothing else is ever indexed. No message text, topic, nickname list, key or
 credential reaches the index. */
nonisolated struct ConversationIndexEntry: Sendable, Equatable {
	enum Kind: String, Sendable {
		case server
		case channel
		case directMessage
	}

	let id: String
	let kind: Kind
	let title: String
	let serverID: String
	let serverName: String
}

nonisolated struct ConversationIndexOptions: Sendable, Equatable {
	/// Servers and channels.
	var indexesConversations: Bool
	/// Direct conversations, which name people. Only when conversations are indexed too.
	var indexesDirectMessages: Bool
}

nonisolated struct ConversationIndexChanges: Sendable, Equatable {
	let upserts: [ConversationIndexEntry]
	let deletions: [String]

	var isEmpty: Bool {
		upserts.isEmpty && deletions.isEmpty
	}
}

/// What to index, and what changed since last time. Pure, so the privacy
/// rules and the diff are testable without a Spotlight index.
nonisolated enum ConversationIndexPlan {
	static func entries(
		servers: [IntentServerSnapshot],
		conversations: [IntentConversationSnapshot],
		options: ConversationIndexOptions
	) -> [ConversationIndexEntry] {
		guard options.indexesConversations else { return [] }

		var entries: [ConversationIndexEntry] = servers.map {
			ConversationIndexEntry(id: $0.id, kind: .server, title: $0.name, serverID: $0.id, serverName: $0.name)
		}
		for conversation in conversations {
			let kind: ConversationIndexEntry.Kind
			switch conversation.kind {
			case .channel:
				kind = .channel
			case .directMessage:
				guard options.indexesDirectMessages else { continue }
				kind = .directMessage
			}
			entries.append(ConversationIndexEntry(
				id: conversation.id,
				kind: kind,
				title: conversation.name,
				serverID: conversation.serverID,
				serverName: conversation.serverName
			))
		}

		var seen: Set<String> = []
		return entries.filter { $0.title.isEmpty == false && seen.insert($0.id).inserted }
	}

	/// The conversations Siri and Spotlight may offer by name as App Shortcut
	/// parameters. They follow the index settings: none with indexing off, and
	/// direct conversations, which name people, only when opted in.
	static func suggestedConversations(
		_ conversations: [IntentConversationSnapshot],
		options: ConversationIndexOptions
	) -> [IntentConversationSnapshot] {
		guard options.indexesConversations else { return [] }
		return conversations.filter { $0.kind == .channel || options.indexesDirectMessages }
	}

	static func changes(
		from previous: [String: ConversationIndexEntry],
		to current: [ConversationIndexEntry]
	) -> ConversationIndexChanges {
		let currentIDs = Set(current.map(\.id))
		return ConversationIndexChanges(
			upserts: current.filter { previous[$0.id] != $0 },
			deletions: previous.keys.filter { currentIDs.contains($0) == false }.sorted()
		)
	}
}

/// What `ConversationIndex` needs from a Spotlight index, so the actor's
/// ordering can be exercised without CoreSpotlight.
nonisolated protocol ConversationIndexWriting: Sendable {
	/// Removes everything this app has indexed.
	func deleteAll() async throws
	func delete(ids: [String]) async throws
	func upsert(_ entries: [ConversationIndexEntry]) async throws
}

/// Writes to the default CoreSpotlight index. It opens the connection inside
/// each call, so no non-`Sendable` index is ever stored or shared.
nonisolated struct CoreSpotlightIndexWriter: ConversationIndexWriting {
	private static let domain = "conversations"

	func deleteAll() async throws {
		try await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Self.domain])
	}

	func delete(ids: [String]) async throws {
		try await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: ids)
	}

	func upsert(_ entries: [ConversationIndexEntry]) async throws {
		try await CSSearchableIndex.default().indexSearchableItems(entries.map(Self.item(for:)))
	}

	private static func item(for entry: ConversationIndexEntry) -> CSSearchableItem {
		let attributes: CSSearchableItemAttributeSet
		switch entry.kind {
		case .server:
			attributes = CSSearchableItemAttributeSet(contentType: .item)
			attributes.contentDescription = String(localized: .ShortcutIntents.indexServerDescription)
		case .channel, .directMessage:
			let entity = ConversationEntity(entry: entry)
			attributes = entity.attributeSet
			attributes.associateAppEntity(entity)
		}
		attributes.title = entry.title
		attributes.displayName = entry.title
		attributes.keywords = [entry.serverName]

		let item = CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: domain, attributeSet: attributes)
		item.expirationDate = .distantFuture
		return item
	}
}

/** Keeps the Spotlight index and the App Shortcut suggestions in step with the
 sidebar and the settings.

 It observes the chat session, waits for a burst of changes to settle and then
 hands the index a snapshot. Turning the setting off deletes the entries and
 withdraws the suggested conversation names. Server names are always suggested. */
@MainActor
final class ConversationIndexCoordinator: ChatSessionPresenting {
	private static let settleDelay = Duration.seconds(2)

	/// One name the system may offer as a parameter of an App Shortcut phrase.
	private struct Suggestion: Hashable {
		let id: String
		let name: String
	}

	private let index: ConversationIndex
	private let actions: any IntentActions
	private let options: @MainActor () -> ConversationIndexOptions
	private let refreshShortcuts: @MainActor () -> Void
	private var pending: Task<Void, Never>?
	/// What the system was last told, so an unchanged sidebar costs no system call.
	private var publishedSuggestions: Set<Suggestion>?

	init(
		actions: any IntentActions,
		writer: some ConversationIndexWriting = CoreSpotlightIndexWriter(),
		options: @escaping @MainActor () -> ConversationIndexOptions = ConversationIndexCoordinator.storedOptions,
		refreshShortcuts: @escaping @MainActor () -> Void = { GlasstualShortcuts.updateAppShortcutParameters() }
	) {
		index = ConversationIndex(writer: writer)
		self.actions = actions
		self.options = options
		self.refreshShortcuts = refreshShortcuts
	}

	isolated deinit {
		pending?.cancel()
	}

	static func storedOptions() -> ConversationIndexOptions {
		ConversationIndexOptions(
			indexesConversations: SettingsStores.live[SettingsKeys.Spotlight.indexConversations],
			indexesDirectMessages: SettingsStores.live[SettingsKeys.Spotlight.indexDirectMessages]
		)
	}

	func schedule() {
		pending?.cancel()
		pending = Task { [weak self] in
			try? await Task.sleep(for: Self.settleDelay)
			guard Task.isCancelled == false else { return }
			await self?.reconcile()
		}
	}

	func reconcile() async {
		let options = options()
		let servers = actions.servers()
		let conversations = actions.conversations()
		if options.indexesConversations {
			await index.apply(ConversationIndexPlan.entries(servers: servers, conversations: conversations, options: options))
		} else {
			await index.removeAll()
		}
		publishSuggestions(servers: servers, conversations: conversations, options: options)
	}

	/// Tells the system the parameter values for the App Shortcut phrases, but
	/// only when they changed. The options filter comes first, so turning the
	/// setting off also withdraws the conversation names.
	private func publishSuggestions(
		servers: [IntentServerSnapshot],
		conversations: [IntentConversationSnapshot],
		options: ConversationIndexOptions
	) {
		let suggested = ConversationIndexPlan.suggestedConversations(conversations, options: options)
		let suggestions = Set(
			servers.map { Suggestion(id: $0.id, name: $0.name) } + suggested.map { Suggestion(id: $0.id, name: $0.name) }
		)
		guard suggestions != publishedSuggestions else { return }
		publishedSuggestions = suggestions
		refreshShortcuts()
	}

	// MARK: ChatSessionPresenting

	func chatSessionListDidChange(_: ChatSession) {
		schedule()
	}

	func chatSessionSidebarDidChange(_: ChatSession) {
		schedule()
	}

	func chatSessionSettingsDidChange(_: ChatSession) {
		schedule()
	}
}
