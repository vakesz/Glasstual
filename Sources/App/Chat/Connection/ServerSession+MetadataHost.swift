// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What ``ProfileMetadata`` reads from the session, and the profiles the
/// session's users and channels keep.
extension ServerSession: MetadataHost {
	var offeredMetadata: MetadataCapabilityValues {
		MetadataCapabilityValues(
			capabilityValues: capabilityNegotiation.offeredCapabilities[MetadataCapabilityValues.capabilityName] ?? []
		)
	}

	/** Written in place rather than through `updateConfig(_:for:)`: the change is
	 the user's own, made live, and announcing it as a reconfiguration would ask
	 an open Server Properties sheet whether to throw its edits away. The next
	 save writes it, and that sheet's own save keeps it. */
	var profilePreference: ServerProfilePreference? {
		get { config.serverProfile }
		set {
			guard newValue != config.serverProfile else { return }
			config.serverProfile = newValue
			environment.chatSession?.savePeriodically()
		}
	}

	var activeChannelNames: [String] {
		conversationList.filter { $0.isChannel && $0.isActive }.map(\.name)
	}

	func applyProfileValue(_ value: String?, forKey key: String, to target: String) -> ProfileChanges {
		if target == "*" {
			guard let myself else { return ProfileChanges() }
			return applyProfileValue(value, forKey: key, to: myself)
		}

		if stringIsChannelName(target) {
			guard let channel = findConversation(target), channel.isChannel, channel.isActive,
			      channel.channelProfile.apply(key: key, value: value)
			else { return ProfileChanges() }
			return ProfileChanges(channels: [casefoldNickname(channel.name)])
		}

		guard environment.settings.showsServerProfiles, let user = findUser(target) else { return ProfileChanges() }
		return applyProfileValue(value, forKey: key, to: user)
	}

	private func applyProfileValue(_ value: String?, forKey key: String, to user: User) -> ProfileChanges {
		var changed = false
		modify(user) { changed = $0.profile.apply(key: key, value: value) }
		return changed ? ProfileChanges(nicknames: [casefoldNickname(user.nickname)]) : ProfileChanges()
	}

	func removeProfiles(_ removal: ProfileRemoval) -> ProfileChanges {
		let ownNickname = myself?.nickname
		var changes = ProfileChanges()

		for user in userList where user.profile.isEmpty == false {
			guard removal != .everyoneElse || user.nickname != ownNickname else { continue }
			if removal != .endOfConnection {
				modify(user) { $0.profile = UserProfile() }
			}
			changes.nicknames.insert(casefoldNickname(user.nickname))
		}

		for channel in conversationList where channel.channelProfile.isEmpty == false {
			channel.channelProfile = UserProfile()
			changes.channels.insert(casefoldNickname(channel.name))
		}

		return changes
	}

	func postProfilesDidChange(_ changes: ProfileChanges, isReset: Bool) {
		SessionProfilesDidChange(
			subject: self, nicknames: changes.nicknames, channels: changes.channels, isReset: isReset
		).post()
	}
}
