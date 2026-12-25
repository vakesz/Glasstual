// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation
import os

private let mentionsLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "Mentions"
)

/** The messages that mentioned the reader, on every server, newest first.

 The list outlives the application: ``MentionStore`` reads it once and writes it
 after a change. A new mention waits up to ``writeInterval`` so that a burst is
 one write. A removal does not wait, because the text it takes away is not meant
 to stay on disk.

 The saved list is read off the main actor, so mentions and removals can arrive
 before it. A removal is remembered until then and applied to what was read. */
@MainActor
@Observable
final class Mentions: MentionRecording {
	/// How many mentions are kept, over all servers.
	static let limit = 2000

	private enum LoadState {
		case notStarted
		case loading(Task<Void, Never>)
		case loaded
	}

	private(set) var records: [MentionRecord] = []
	/// Counts the changes to ``records``, for a view to watch in place of
	/// comparing the whole list.
	private(set) var revision = 0
	/// Whether the last save failed, so what is listed is gone after quitting.
	private(set) var savingFailed = false

	@ObservationIgnored private let store: MentionStore
	@ObservationIgnored private let writeInterval: Duration
	/// Whether the reader wants a list at all.
	@ObservationIgnored private let isKept: () -> Bool

	@ObservationIgnored private var loadState = LoadState.notStarted
	@ObservationIgnored private var removalsBeforeLoad: [MentionRemoval] = []

	/// Whether ``records`` differs from the file, and whether the file has to
	/// follow without waiting.
	@ObservationIgnored private var isUnsaved = false
	@ObservationIgnored private var isUrgent = false
	/// Whether the next save also deletes what the store set aside.
	@ObservationIgnored private var erasesEverything = false
	@ObservationIgnored private var writer: Task<Void, Never>?
	@ObservationIgnored private var delay: Task<Void, Never>?

	init(
		store: MentionStore,
		writeInterval: Duration = .seconds(2),
		isKept: @escaping () -> Bool = { SettingsKeys.Logging.logHighlights.value }
	) {
		self.store = store
		self.writeInterval = writeInterval
		self.isKept = isKept
	}

	// MARK: - Life cycle

	/// Reads the saved list. With the list turned off, deletes it instead: the
	/// setting can change while the application is not running.
	func start() {
		guard case .notStarted = loadState else { return }
		guard isKept() else {
			loadState = .loaded
			remove(.everything)
			return
		}
		loadState = .loading(Task { [store] in
			await finishLoading(store.load())
		})
	}

	private func finishLoading(_ stored: [MentionRecord]) {
		let recorded = records
		let kept = stored.filter { record in
			removalsBeforeLoad.contains { $0.covers(record) } == false
		}
		loadState = .loaded
		removalsBeforeLoad = []
		records = Array(kept.sorted { $0.date > $1.date }.prefix(Self.limit))
		revision += 1
		if records.count != stored.count {
			save(immediately: true)
		}
		for record in recorded.reversed() {
			insert(record)
		}
	}

	/// Writes what is not saved yet, without waiting. Called as the application
	/// quits.
	func flush() async {
		if case let .loading(task) = loadState {
			await task.value
		}
		if isUnsaved {
			save(immediately: true)
		}
		await writer?.value
	}

	/// The setting that keeps the list was changed. Turning it off deletes the
	/// list and its file.
	func settingDidChange() {
		if isKept() == false {
			remove(.everything)
		}
	}

	// MARK: - Changes

	func recordMention(_ line: ChatLine, in conversation: Conversation) {
		/* A direct chat is between two computers and the console is not a
		 conversation, and neither has a history. A line marked as encrypted is
		 not copied anywhere. */
		guard isKept(), conversation.isDirectChat == false, conversation.isConsole == false,
		      line.isEncrypted == false, let session = conversation.associatedSession
		else { return }
		start()
		insert(MentionRecord(line: line, in: conversation, on: session))
	}

	func forgetMention(ofMessage identifier: String, on session: ServerSession) {
		guard identifier.isEmpty == false else { return }
		remove(.message(identifier: identifier, server: session.uniqueIdentifier))
	}

	func forgetMentions(in conversation: Conversation) {
		guard let session = conversation.associatedSession else { return }
		remove(.conversation(
			identifier: conversation.uniqueIdentifier, name: conversation.name, server: session.uniqueIdentifier
		))
	}

	func forgetMentions(on session: ServerSession) {
		remove(.server(session.uniqueIdentifier))
	}

	func remove(_ removal: MentionRemoval) {
		start()
		if case .loading = loadState {
			removalsBeforeLoad.append(removal)
		}
		let kept = records.filter { removal.covers($0) == false }
		if kept.count != records.count {
			records = kept
			revision += 1
			save(immediately: true)
		}
		if removal == .everything {
			erasesEverything = true
			save(immediately: true)
		}
	}

	private func insert(_ record: MentionRecord) {
		guard records.contains(where: { $0.isSameMessage(as: record) }) == false else { return }
		// History the server replays can be older than what is listed already.
		let index = records.firstIndex { $0.date <= record.date } ?? records.endIndex
		guard index < Self.limit else { return }
		records.insert(record, at: index)
		if records.count > Self.limit {
			records.removeLast(records.count - Self.limit)
		}
		revision += 1
		save(immediately: false)
	}

	// MARK: - Saving

	private func save(immediately: Bool) {
		isUnsaved = true
		if immediately {
			isUrgent = true
			delay?.cancel()
		}
		guard writer == nil else { return }
		writer = Task { await writeUntilSaved() }
	}

	/// One write at a time, each of the list as it is when the write begins. A
	/// change made during a write is written by the next one.
	private func writeUntilSaved() async {
		defer { writer = nil }
		if case let .loading(task) = loadState {
			await task.value
		}
		while isUnsaved {
			if isUrgent == false {
				let delay = Task { [writeInterval] in _ = try? await Task.sleep(for: writeInterval) }
				self.delay = delay
				await delay.value
				self.delay = nil
			}
			let erases = erasesEverything
			isUnsaved = false
			isUrgent = false
			erasesEverything = false
			do {
				if erases {
					try await store.erase()
				}
				try await store.save(records)
				savingFailed = false
			} catch {
				mentionsLogger.error("Could not save the mentions: \(error.localizedDescription, privacy: .public)")
				// The next change, or quitting, tries again.
				isUnsaved = true
				erasesEverything = erasesEverything || erases
				savingFailed = true
				return
			}
		}
	}
}
