// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// Connecting, joining, and the behaviour of the connection itself.
	enum Connection {
		private static let group = "Connection -> "

		static let autojoinOnInvite = SettingsKey(group + "Autojoin On Invite", default: false)

		static let autojoinDelayAfterIdentification = SettingsKey(
			group + "Autojoin Delay After Identification",
			default: 0.0,
			validation: { $0.isFinite && $0 >= 0 && $0 < Double(Int64.max) / 1_000_000_000 }
		)

		static let disconnectOnSleep = SettingsKey(group + "Disconnect On Sleep", default: true)

		/// Holds off idle system sleep while a server is logged in.
		static let preventSleepWhileConnected = SettingsKey(
			group + "Prevent Sleep While Connected",
			default: false
		)
		static let awayOnScreenSleep = SettingsKey(group + "Away On Screen Sleep", default: false)
		/// Marks the user away once the Mac has had no input for `idleAwayMinutes`.
		static let awayOnIdle = SettingsKey(group + "Away On Idle", default: false)
		static let idleAwayMinutes = SettingsKey(
			group + "Idle Away Minutes",
			default: IdleAwayDecision.defaultMinutes,
			validation: {
				$0.isFinite && $0 >= IdleAwayDecision.minimumMinutes && $0 <= IdleAwayDecision.maximumMinutes
			}
		)
		/// The away comment while idle. Empty uses the localized default.
		static let idleAwayMessage = SettingsKey(group + "Idle Away Message", default: "")
		static let displayServerMOTD = SettingsKey(group + "Display Server MOTD", default: true)
		static let rejoinOnKick = SettingsKey(group + "Rejoin On Kick", default: false)
		static let sendTypingNotifications = SettingsKey(group + "Send Typing Notifications", default: true)
		static let displayTypingNotifications = SettingsKey(
			group + "Display Typing Notifications",
			default: true
		)
		static let confirmQuit = SettingsKey(group + "Confirm Quit", default: true)
		static let requestChatHistory = SettingsKey(group + "Request Chat History", default: true)
		static let synchronizeReadMarkers = SettingsKey(group + "Synchronize Read Markers", default: true)
		/// Opens direct conversations with messages that arrived while disconnected.
		static let discoverMissedDirectMessages = SettingsKey(
			group + "Discover Missed Direct Messages",
			default: true
		)
		/// Files a private message tagged with a joined channel's context in that channel.
		static let showChannelContextMessagesInChannel = SettingsKey(
			group + "Show Channel Context Messages In Channel",
			default: true
		)

		static let echoMessageCapability = SettingsKey(
			group + "Echo Message Capability",
			default: false
		)

		/** The IRCv3 capabilities the user switched off, by their wire name.

		 Absence is the enabled state, so a capability added to the registry
		 later starts enabled, and a name left behind by a capability that was
		 removed does nothing. */
		static let disabledCapabilities = SettingsKey(
			group + "Disabled Capabilities",
			default: [String]()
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

nonisolated extension SettingsKeys {
	/// The servers the application connects to, and everything hanging off
	/// them: conversations, per-server address book entries, per-server
	/// highlights.
	enum Sessions {
		private static let group = "Sessions -> "

		/** Every configured server, as the property list the chat session writes.

		 The single most valuable thing in the store, so it is declared here
		 beside every other name rather than as a global beside the code that
		 decodes it. Decoding stays with that code; the name is a setting. */
		static let serverSessions = UntypedSettingsKey(group + "Server Sessions")

		static let all: [any AnySettingsKey] = [serverSessions]
	}
}

nonisolated extension SettingsKeys {
	/// The identity a new connection is seeded with.
	enum Identity {
		private static let group = "Identity -> "
		/// Bounds imported free text: a multi-megabyte nickname would persist,
		/// render and re-send on the wire.
		private static let maximumIdentityLength = 512

		static let nickname = SettingsKey(
			group + "Nickname",
			default: "Guest",
			validation: { $0.count <= maximumIdentityLength }
		)
		static let awayNickname = SettingsKey(
			group + "Away Nickname",
			default: "",
			validation: { $0.count <= maximumIdentityLength }
		)
		static let username = SettingsKey(
			group + "Username",
			default: "glasstual",
			validation: { $0.count <= maximumIdentityLength }
		)
		static let realName = SettingsKey(
			group + "Real Name",
			default: "Glasstual User",
			validation: { $0.count <= maximumIdentityLength }
		)

		static let ctcpVersionMasquerade = SettingsKey(
			group + "CTCP Version Masquerade",
			default: "",
			traits: .unregistered,
			validation: { $0.count <= maximumIdentityLength }
		)

		static let onboardingCompleted = SettingsKey(group + "Onboarding Completed", default: false)

		static let all: [any AnySettingsKey] = [
			nickname, awayNickname, username, realName, ctcpVersionMasquerade, onboardingCompleted,
		]
	}
}

nonisolated extension SettingsKeys {
	/// What Spotlight is told about. Only names ever go in: never message text.
	enum Spotlight {
		private static let group = "Spotlight -> "

		/// Servers and channels, by name.
		static let indexConversations = SettingsKey(group + "Index Conversations", default: true)

		/// Direct conversations, which are named after people.
		static let indexDirectMessages = SettingsKey(group + "Index Direct Messages", default: false)

		static let all: [any AnySettingsKey] = [indexConversations, indexDirectMessages]
	}
}
