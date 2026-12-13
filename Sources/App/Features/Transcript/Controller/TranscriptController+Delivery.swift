// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension TranscriptController {
	func updateDeliveryState(
		forLineNumber lineNumber: String,
		state: ChatLineDeliveryState,
		messageIdentifier: String?,
		reason: String?
	) {
		guard let update = transcriptProjection.updateDelivery(
			lineNumber: lineNumber,
			state: state,
			messageIdentifier: messageIdentifier,
			reason: reason,
			isDisplayed: backingView?.containsLine(identifier: lineNumber) == true
		) else { return }
		forgetRetiredProjectionMessages()
		guard transcriptProjection.phase == .active else {
			return
		}
		enqueueMainActorWork { [weak self] in
			self?.applyDeliveryUpdate(update)
		}
	}

	func applyDeliveryUpdate(_ update: TranscriptDeliveryUpdate) {
		let previousIdentifier: String? = if let backingView, let index = backingView.document.index(ofLine: update.lineNumber) {
			backingView.document[index].messageIdentifier
		} else {
			nil
		}
		backingView?.updateDelivery(update)
		transcriptProjection.deliveryWasApplied(update)
		forgetRetiredProjectionMessages()
		if let previousIdentifier, !MessageIdentifierKey.equal(previousIdentifier, update.messageIdentifier) {
			/* The ledger is what a replay or re-render draws reactions from, so
			 the ones the row showed under its old identity follow it. */
			if let identifier = update.messageIdentifier {
				reactions.carry(from: previousIdentifier, to: identifier)
			}
			forgetReactions(for: [previousIdentifier])
		}
		if let identifier = update.messageIdentifier, let merged = reactions.reactions(forMessage: identifier) {
			backingView?.updateReactions(merged, messageIdentifier: identifier)
		}
	}

	/// A correlated echo replaces the pending local message under the same identity.
	/// Queue it behind the original print so even an immediate echo reaches a row.
	func replacePendingLine(_ line: ChatLine, reason: String?) {
		guard !terminating, let item = associatedItem else { return }
		if lastLineStorage?.uniqueIdentifier == line.uniqueIdentifier {
			lastLineStorage = line
		}
		let context = makeRenderContext(includingMembers: line.lineType.mentionsMembers)
		let mark = line.nickname.flatMap { associatedConversation?.findMember($0)?.mark } ?? ""
		let snapshot = ChatLineSnapshot(line, in: context, modeSymbol: mark)
		let viewIdentifier = item.uniqueIdentifier
		enqueueRenderJob(cost: .cpu) {
			PrintedLineRender(result: Self.renderJob(TranscriptRenderRequest(line: snapshot, context: context)),
			                  scrollbackEntry: line.scrollbackEntry(forView: viewIdentifier))
		} apply: { [weak self] rendered in
			guard let self, !terminating else { return }
			if let update = transcriptProjection.updateDelivery(
				lineNumber: line.uniqueIdentifier, state: line.deliveryState,
				messageIdentifier: line.messageIdentifier, reason: reason,
				isDisplayed: backingView?.containsLine(identifier: line.uniqueIdentifier) == true,
				replacement: rendered.result.transcriptLine
			) {
				if transcriptProjection.phase == .active {
					applyDeliveryUpdate(update)
					if rendered.result.processesInlineMedia {
						processInlineMedia(rendered.result.links, atLineNumber: line.uniqueIdentifier)
					}
				}
				forgetRetiredProjectionMessages()
			}
			if let entry = rendered.scrollbackEntry {
				scrollback.replaceEntry(entry, for: line)
			}
		}
	}
}

/** The lines that have been handed to a render and not applied to a view yet,
 in the order they were printed.

 Lines are applied in the order they were printed, so the one being withdrawn is
 almost always the first still waiting: withdrawing it moves a head rather than
 shifting every line behind it, and the storage is compacted once the head is
 past half of it. */
nonisolated struct PendingLineQueue: Sendable {
	private var storage: [ChatLine] = []
	private var head = 0

	/// The lines still waiting, oldest first.
	var lines: ArraySlice<ChatLine> {
		storage[head...]
	}

	mutating func append(_ chatLine: ChatLine) {
		storage.append(chatLine)
	}

	mutating func withdraw(_ chatLine: ChatLine) {
		if head < storage.count, storage[head].uniqueIdentifier == chatLine.uniqueIdentifier {
			head += 1
			if head * 2 >= storage.count {
				storage.removeFirst(head)
				head = 0
			}
			return
		}
		storage.removeFirst(head)
		head = 0
		storage.removeAll { $0.uniqueIdentifier == chatLine.uniqueIdentifier }
	}

	mutating func removeAll() {
		storage.removeAll()
		head = 0
	}
}
