// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerSession {
	func receiveMode(_ message: Message) {
		guard message.params.count > 1, let channelName = message.params.first else { return }
		let sender = message.senderNickname ?? ""
		let modeString = message.sequence(1)

		guard stringIsChannelName(channelName) else {
			if applyMessageRules(to: message, as: .command("UMODE"), text: modeString, destination: nil) {
				print(
					String(localized: .IRC.setsMode(sender, modeString)),
					by: nil,
					in: nil,
					as: .mode,
					command: message.command,
					receivedAt: message.receivedAt
				)
			}
			return
		}

		guard let channel = findConversation(channelName), channel.isChannel else { return }
		if !message.isPrintOnlyMessage, let modeInfo = channel.modeInfo {
			for mode in modeInfo.updateModes(modeString) where mode.isModeForChangingMemberMode(on: self) {
				channel.changeMember(mode.modeParameter ?? "", mode: mode.modeSymbol, value: mode.modeIsSet)
			}
		}

		if applyMessageRules(to: message, text: modeString, destination: channel),
		   printsGeneralEvent(isLocalUser: false, in: channel, ignoring: nil)
		{
			print(
				String(localized: .IRC.setsMode(sender, modeString)),
				by: nil,
				in: channel,
				as: .mode,
				command: message.command,
				receivedAt: message.receivedAt
			)
		}
		if !message.isPrintOnlyMessage {
			output?.updateTitle(for: channel)
		}
	}

	func receiveTopic(_ message: Message) {
		guard message.params.count == 2,
		      let channel = findConversation(message.params[0]), channel.isChannel
		else { return }
		let topic = message.params[1]
		if !message.isPrintOnlyMessage {
			channel.topic = topic
		}
		guard applyMessageRules(to: message, text: topic, destination: channel) else { return }
		print(
			String(localized: .IRC.changedTheTopic(message.senderNickname ?? "", topic)),
			by: nil,
			in: channel,
			as: .topic,
			command: message.command, receivedAt: message.receivedAt
		)
	}

	func receiveInvite(_ message: Message) {
		guard message.params.count == 2 else { return }
		let sender = message.senderNickname ?? ""
		let invitee = message.params[0]
		let channelName = message.params[1]
		let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))

		guard nicknameIsMyself(invitee) else {
			guard ignore?.ignoreGeneralEventMessages != true else { return }
			/* An invitation addressed to somebody else reaches a client only
			 through `invite-notify`, so one that arrives without it is not an
			 event this session asked to be told about. */
			guard isCapabilityEnabled(.inviteNotify), let channel = findConversation(channelName),
			      applyMessageRules(to: message, text: channelName, destination: channel)
			else { return }
			print(
				String(localized: .IRC.invitedToJoin(sender, invitee, channelName)),
				by: nil,
				in: channel,
				as: .invite,
				command: message.command, receivedAt: message.receivedAt
			)
			return
		}

		guard ignore?.ignorePrivateMessages != true else { return }

		let text = String(localized: .IRC.invitedYouToJoin(
			sender,
			message.sender.username ?? "",
			message.sender.address ?? "",
			channelName
		))
		if applyMessageRules(to: message, text: channelName, destination: nil) {
			let selectedConversation = output?.selectedConversation(on: self)
			print(text, by: nil, in: selectedConversation, as: .invite, command: message.command,
			      receivedAt: message.receivedAt)
		}
		/* A replayed invitation is a record. Announcing it or joining from it
		 would act on an invitation that may have lapsed long ago. */
		guard message.isReplayed == false else { return }
		// `JOIN 0` is the "leave every channel" form, and the invite target is
		// whatever the inviting user typed, so only real channel names may be
		// joined, here or from the notification.
		let isChannel = stringIsChannelName(channelName)
		let autojoins = isChannel && environment.settings.autojoinOnInvite
		notifyEvent(
			.invite, lineType: .invite, target: nil, nickname: sender, text: channelName,
			invitedChannel: isChannel && !autojoins ? channelName : nil
		)
		if autojoins {
			joinUnlistedChannel(channelName)
		}
	}
}
