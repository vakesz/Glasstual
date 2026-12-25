// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Localized dialog copy")
struct LocalizationCatalogBoundaryTests {
	@Test("A channel access list's count states a limit only where there is one, and says when it was cut")
	func channelMaskListCopyAndFormatting() {
		#expect(ChannelMaskListModel.entryCountDescription(4, maximum: 0, isTruncated: false) == "4 entries")
		#expect(ChannelMaskListModel.entryCountDescription(4, maximum: 100, isTruncated: false) == "4 of 100 entries")
		/* A list cut at the window's cap must not read as a complete one that
		 happens to be exactly that long. */
		#expect(ChannelMaskListModel.entryCountDescription(4, maximum: 100, isTruncated: true) == "First 4 entries")
	}

	/** The three counts above an access list used to mix the number format style's
	 grouped output with a raw `%ld`, so the same number was grouped in one of
	 them and printed bare in the others. */
	@Test("Every count above an access list formats its number the same way")
	func accessListCountsFormatOneNumberOneWay() {
		let formatted = 20000.formatted(.number)

		#expect(ChannelMaskListModel.entryCountDescription(20000, maximum: 0, isTruncated: false).contains(formatted))
		#expect(ChannelMaskListModel.entryCountDescription(20000, maximum: 50000, isTruncated: false).contains(formatted))
		#expect(ChannelMaskListModel.entryCountDescription(20000, maximum: 50000, isTruncated: true).contains(formatted))
	}
}
