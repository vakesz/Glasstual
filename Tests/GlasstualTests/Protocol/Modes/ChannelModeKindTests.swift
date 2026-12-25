// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// ISUPPORT `CHANMODES` groups used to be stored as integers with 100 standing
/// in for a PREFIX mode. These pin the decoding now that the group is a type.
@MainActor
struct ChannelModeKindTests {
	private func supportInfo(_ configuration: String) -> ISupport {
		let supportInfo = ISupport()
		supportInfo.processConfigurationData(configuration)

		return supportInfo
	}

	@Test
	func decodesTheFourChanModesGroupsInOrder() {
		let info = supportInfo("CHANMODES=beI,k,l,imnpst")

		#expect(info.channelModeKinds["b"] == .list)
		#expect(info.channelModeKinds["e"] == .list)
		#expect(info.channelModeKinds["k"] == .setting)
		#expect(info.channelModeKinds["l"] == .settingWhenSet)
		#expect(info.channelModeKinds["t"] == .flag)
	}

	/// Groups past D have no defined meaning, so their modes are not recorded
	/// and read back as taking no parameter.
	@Test
	func ignoresGroupsBeyondTheFourthOne() {
		let info = supportInfo("CHANMODES=b,k,l,t,XY")

		#expect(info.channelModeKinds["X"] == nil)
		#expect(info.modeHasParameter("X", whenModeIsSet: true) == false)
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

	/// Replacing CHANMODES must not drop what PREFIX contributed, and the two
	/// tokens arrive in either order.
	@Test
	func replacingChanModesKeepsThePrefixModes() {
		let info = supportInfo("PREFIX=(qaohv)~&@%+")

		info.processConfigurationData("CHANMODES=beI,k,l,imnpst")

		for symbol in "qaohv" {
			#expect(info.channelModeKinds[ChannelModeSymbol(symbol)] == .userPrefix)
		}

		#expect(info.channelModeKinds["b"] == .list)
	}

	@Test(arguments: [
		(ChannelModeKind.list, ModeParameterPolicy.always),
		(.setting, .always),
		(.userPrefix, .always),
		(.settingWhenSet, .onlyWhenSet),
		(.flag, .never),
	])
	func mapsEachKindToItsParameterPolicy(testCase: (ChannelModeKind, ModeParameterPolicy)) {
		#expect(testCase.0.parameterPolicy == testCase.1)
	}

	@Test
	func onlyRequiresAParameterForASettingWhenSetWhileItIsBeingSet() {
		#expect(ModeParameterPolicy.onlyWhenSet.requiresParameter(whenModeIsSet: true))
		#expect(ModeParameterPolicy.onlyWhenSet.requiresParameter(whenModeIsSet: false) == false)
		#expect(ModeParameterPolicy.always.requiresParameter(whenModeIsSet: false))
		#expect(ModeParameterPolicy.never.requiresParameter(whenModeIsSet: true) == false)
	}

	@Test
	func parsesModeParametersAccordingToTheDecodedGroups() {
		let info = supportInfo("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")
		let modes = info.parseModes("+ol alice 10 -k")

		#expect(modes.count == 3)
		#expect(modes[0].modeSymbol == "o")
		#expect(modes[0].modeParameter == "alice")
		#expect(modes[1].modeSymbol == "l")
		#expect(modes[1].modeParameter == "10")
		#expect(modes[2].modeSymbol == "k")
		// Clearing a group B mode still carries its parameter, and there is none.
		#expect(modes[2].modeParameter == nil)
	}
}
