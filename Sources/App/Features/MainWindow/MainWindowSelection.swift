// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/** The one chat item the main window has open.

 The sidebar draws it, the window shows its conversation, and both read it
 here. Every change goes through ``choose(_:)``, which reports it once, so what
 depends on the selection hears about each change exactly once. */
@MainActor
@Observable
final class MainWindowSelection {
	private(set) var item: ChatItem?
	/// The item that was open before this one, for the command that goes back.
	private(set) var previousItemIdentifier: String?

	/// Hears about every change made through ``choose(_:)``, after it is made.
	@ObservationIgnored var onChange: (_ from: ChatItem?, _ to: ChatItem?) -> Void = { _, _ in }

	/// Opens `newItem`, or nothing. Choosing the open item again is no change.
	func choose(_ newItem: ChatItem?) {
		guard item !== newItem else { return }
		let oldItem = item
		previousItemIdentifier = oldItem?.uniqueIdentifier
		item = newItem
		onChange(oldItem, newItem)
	}

	/// Takes `newItem` without reporting it, for a window that is going away.
	func adopt(_ newItem: ChatItem?) {
		item = newItem
	}

	/** The item to open once the rows of `excluded` are gone.

	 The nearest item at or after `row`, where the open one is listed, or the
	 last one before it. The items are compared by identity rather than by
	 index, so a server that is being closed takes its own conversations out of
	 the running without the caller turning them into row numbers. */
	static func replacement(
		atRow row: Int, in items: [ChatItem], excluding excluded: Set<ObjectIdentifier>
	) -> ChatItem? {
		let candidates = items.enumerated().filter { excluded.contains(ObjectIdentifier($0.element)) == false }
		return candidates.first { $0.offset >= row }?.element ?? candidates.last?.element
	}
}
