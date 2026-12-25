// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What an ignore entry ignores, as `/ignore` names it.
nonisolated enum IgnoreFlag: String, CaseIterable, Sendable {
	case publicMessages = "public"
	case privateMessages = "private"
	case notices
	case ctcp
	case dcc
	case events
	case media
	case highlights
	case mute

	/// The settings of an entry this names.
	private var paths: [AddressBookEntry.FlagPath] {
		switch self {
		case .publicMessages: [\.ignorePublicMessages]
		case .privateMessages: [\.ignorePrivateMessages]
		case .notices: [\.ignoreNoticeMessages]
		case .ctcp: [\.ignoreClientToClientProtocol]
		case .dcc: [\.ignoreFileTransferRequests]
		case .events: [\.ignoreGeneralEventMessages]
		case .media: [\.ignoreInlineMedia]
		case .highlights: [\.ignorePublicMessageHighlights, \.ignorePrivateMessageHighlights]
		case .mute: [\.muteMessages]
		}
	}

	/// Whether `entry` ignores this.
	func isSet(in entry: AddressBookEntry) -> Bool {
		paths.allSatisfy { entry[keyPath: $0] }
	}

	func set(_ enabled: Bool, on entry: inout AddressBookEntry) {
		for path in paths {
			entry[keyPath: path] = enabled
		}
	}
}
