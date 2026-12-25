// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// How withdrawing or replacing ISUPPORT `CHANMODES` changes the mode
/// classification.
@MainActor
struct ChannelModeKindTests {
	private func supportInfo(_ configuration: String) -> ISupport {
		let supportInfo = ISupport()
		supportInfo.processConfigurationData(configuration)

		return supportInfo
	}

	/// `-CHANMODES` fell through every reset helper, so the classification
	/// stayed at whatever the withdrawn token had set.
	@Test
	func withdrawingChanModesRestoresTheDefaultClassification() {
		let info = supportInfo("CHANMODES=beI,k,l,imnpst")

		info.processConfigurationData("-CHANMODES")

		#expect(info.channelModeKinds["b"] == nil)
		#expect(info.channelModeKinds["o"] == .userPrefix)
		#expect(info.channelModeKinds["v"] == .userPrefix)
	}

	/// The table used to be merged into, so a shorter CHANMODES left the modes
	/// it dropped behind and their parameters went to the wrong mode.
	@Test
	func aShorterChanModesReplacesTheTable() {
		let info = supportInfo("CHANMODES=beI,k,l,imnpst")

		info.processConfigurationData("CHANMODES=b,k,l,imnpst")

		#expect(info.channelModeKinds["b"] == .list)
		#expect(info.channelModeKinds["e"] == nil)
		#expect(info.channelModeKinds["I"] == nil)
	}
}
