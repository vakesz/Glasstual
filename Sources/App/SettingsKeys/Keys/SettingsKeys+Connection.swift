// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// Connecting, joining, and the behaviour of the connection itself.
	enum Connection {
		private static let group = "Connection -> "

		static let autojoinOnInvite = SettingsKey(
			group + "Autojoin On Invite",
			default: false,
			shown: .in(.general, as: .Settings.generalAutojoinOnInvite)
		)

		static let autojoinDelayAfterIdentification = SettingsKey(
			group + "Autojoin Delay After Identification",
			default: 0.0,
			shown: .in(.floodControl, as: .Settings.floodControlIdentifyDelayLabel),
			validation: { $0.isFinite && $0 >= 0 && $0 < Double(Int64.max) / 1_000_000_000 }
		)

		static let disconnectOnSleep = SettingsKey(
			group + "Disconnect On Sleep",
			default: true,
			shown: .in(.general, as: .Settings.generalDisconnectOnSleep)
		)

		/// Holds off idle system sleep while a server is logged in.
		static let preventSleepWhileConnected = SettingsKey(
			group + "Prevent Sleep While Connected",
			default: false,
			shown: .in(.general, as: .Settings.preventSleepWhileConnected)
		)

		static let awayOnScreenSleep = SettingsKey(
			group + "Away On Screen Sleep",
			default: false,
			shown: .in(.general, as: .Settings.generalAwayOnScreenSleep)
		)

		/// Marks the user away once the Mac has had no input for `idleAwayMinutes`.
		static let awayOnIdle = SettingsKey(
			group + "Away On Idle",
			default: false,
			shown: .in(.general, as: .Settings.generalAwayOnIdle)
		)

		static let idleAwayMinutes = SettingsKey(
			group + "Idle Away Minutes",
			default: IdleAwayDecision.defaultMinutes,
			shown: .in(.general, as: .Settings.generalAwayIdleThreshold),
			validation: {
				$0.isFinite && $0 >= IdleAwayDecision.minimumMinutes && $0 <= IdleAwayDecision.maximumMinutes
			}
		)

		/// The away comment while idle. Empty uses the localized default.
		static let idleAwayMessage = SettingsKey(
			group + "Idle Away Message",
			default: "",
			shown: .in(.general, as: .Settings.generalAwayIdleMessage)
		)

		static let displayServerMOTD = SettingsKey(
			group + "Display Server MOTD",
			default: true,
			shown: .in(.style, as: .Settings.styleShowMotd)
		)

		static let rejoinOnKick = SettingsKey(
			group + "Rejoin On Kick",
			default: false,
			shown: .in(.general, as: .Settings.generalRejoinOnKick)
		)

		static let sendTypingNotifications = SettingsKey(
			group + "Send Typing Notifications",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3SendTypingNotifications)
		)

		static let displayTypingNotifications = SettingsKey(
			group + "Display Typing Notifications",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3DisplayTypingNotifications)
		)

		static let confirmQuit = SettingsKey(
			group + "Confirm Quit",
			default: true,
			shown: .in(.general, as: .Settings.generalConfirmQuit)
		)

		static let requestChatHistory = SettingsKey(
			group + "Request Chat History",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3RequestChatHistory)
		)

		static let synchronizeReadMarkers = SettingsKey(
			group + "Synchronize Read Markers",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3SynchronizeReadMarkers)
		)

		/// Opens direct conversations with messages that arrived while disconnected.
		static let discoverMissedDirectMessages = SettingsKey(
			group + "Discover Missed Direct Messages",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3DiscoverMissedDirectMessages)
		)

		/// Files a private message tagged with a joined channel's context in that channel.
		static let showChannelContextMessagesInChannel = SettingsKey(
			group + "Show Channel Context Messages In Channel",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3ShowChannelContextInChannel)
		)

		/// On, because the echo is where a sent message's identifier comes from,
		/// and a reaction or a deletion names the message by it.
		static let echoMessageCapability = SettingsKey(
			group + "Echo Message Capability",
			default: true,
			shown: .in(.ircv3, as: .Settings.ircv3EchoMessage)
		)

		/** The IRCv3 capabilities the user switched off, by their wire name.

		 Absence is the enabled state, so a capability added to the registry
		 later starts enabled, and a name left behind by a capability that was
		 removed does nothing. */
		static let disabledCapabilities = SettingsKey(
			group + "Disabled Capabilities",
			default: [String](),
			shown: .in(.ircv3, as: .Settings.ircv3Capabilities)
		)

		static let stsPolicies = UntypedSettingsKey(
			group + "STS Policies",
			default: .emptyDictionary,
			traits: .excludedFromExport
		)

		/// The certificates and older cipher suites the user agreed to, by
		/// server. Excluded from export, so an imported file cannot add trust.
		static let serverApprovals = UntypedSettingsKey(
			group + "Server Approvals",
			default: .emptyDictionary,
			traits: .excludedFromExport
		)

		static let all: [any AnySettingsKey] = [
			autojoinOnInvite, autojoinDelayAfterIdentification, disconnectOnSleep, awayOnScreenSleep,
			awayOnIdle, idleAwayMinutes, idleAwayMessage,
			displayServerMOTD, rejoinOnKick, sendTypingNotifications, displayTypingNotifications,
			confirmQuit, requestChatHistory, synchronizeReadMarkers, echoMessageCapability,
			disabledCapabilities, stsPolicies, serverApprovals, preventSleepWhileConnected,
			showChannelContextMessagesInChannel, discoverMissedDirectMessages,
		]
	}
}
