// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import IRCProtocol

private enum MenuChannelSuppressionKey: String {
	case deleteChannel = "Delete Channel"
}

// MARK: - Channel and conversation commands

extension MenuActionController {
	@objc func toggleFavorite(_: Any?) {
		guard isRunning, let conversation = context.selectedConversation else { return }
		mainWindow.sidebar.toggleFavorite(conversation)
		chatSession?.save()
	}

	/// Every item of the Notifications submenu: a level, a mute to start, or Unmute.
	@objc func changeConversationNotifications(_ sender: NSMenuItem?) {
		guard isRunning, let command = sender?.command, let conversation = context.selectedConversation else { return }
		var notifications = conversation.config.notifications
		if let level = command.notificationLevel {
			notifications.level = level
		} else if let duration = command.muteDuration {
			notifications.mute = duration.mute(from: .now)
		} else if command == .unmuteConversation {
			notifications.mute = .off
		}
		conversation.setNotifications(notifications)
	}

	/// Chooses files to upload to the server's file host. A sheet asks before
	/// any of them is sent.
	@objc func uploadFile(_: Any?) {
		guard isRunning, let conversation = context.selectedConversation, FileUploads.isAvailable(in: conversation)
		else { return }
		mainWindow.sheetModel.chooseTransferFiles { [uploads = services.uploads] urls in
			uploads.start(urls.map(FileUploadSource.file), in: conversation)
		}
	}

	@objc func joinChannel(_: Any?) {
		guard isRunning, let session = context.selectedSession, let channel = context.selectedConversation,
		      session.canJoin(channel)
		else { return }
		session.join(channel)
		mainWindow.select(channel)
	}

	/// Channel ▸ Leave and Conversation ▸ Close are one command: a `#channel` is
	/// parted, anything else is closed.
	@objc func leaveConversation(_: Any?) {
		guard isRunning, let session = context.selectedSession, let conversation = context.selectedConversation,
		      conversation.associatedSession === session
		else { return }
		if conversation.isChannel {
			guard session.canJoinChannels, conversation.isActive else { return }
			session.part(conversation)
		} else {
			chatSession?.destroyConversation(conversation)
		}
	}

	@objc func addChannel(_: Any?) {
		guard isRunning, let session = context.selectedSession else { return }
		sheets.presentChannelProperties(for: nil, on: session)
	}

	/// The confirmation before a channel is deleted.
	static func deleteChannelRequest(name: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.Deletion.confirmationTitle(named: name),
			body: PromptStrings.Deletion.warning(for: .channel),
			defaultButton: PromptStrings.Action.delete,
			alternateButton: PromptStrings.Action.cancel,
			destructiveButton: .default,
			suppressionKey: MenuChannelSuppressionKey.deleteChannel.rawValue,
			keywords: [.default: .delete, .alternate: .cancel]
		)
	}

	/// Removes the selected `#channel` for good, once the answer confirms it.
	/// Any other conversation is closed rather than deleted: see
	/// ``leaveConversation(_:)``.
	@objc func deleteConversation(_: Any?) {
		guard isRunning, let channel = context.selectedConversation, channel.isChannel, let chatSession else { return }
		let completion: @MainActor (PromptAnswer) -> Void = { answer in
			guard answer.response == .default, self.isRunning else { return }
			chatSession.destroyConversation(channel)
			chatSession.save()
		}
		let scope = channel.associatedSession?.promptScope(
			in: channel, boundToConnection: false, revealsMainWindow: false
		) ?? PromptScope(origin: .application, revealsMainWindow: false)
		services.prompts.present(Self.deleteChannelRequest(name: channel.name), about: scope, completion: completion)
	}

	@objc func copyUniqueIdentifier(_: Any?) {
		guard let identifier = context.selectedConversation?.uniqueIdentifier else { return }
		NSPasteboard.general.stringContent = identifier
	}

	/// The transcript's channel-name menu, whose item carries the name.
	@objc func joinChannelClicked(_ sender: NSMenuItem?) {
		guard let channelName = sender?.userInfoString else { return }
		joinChannel(named: channelName)
	}

	/// A channel name the reader activated in the transcript, which carries no
	/// menu item of its own.
	func joinChannel(named channelName: String) {
		guard isRunning, let session = context.selectedSession, session.canJoinChannels,
		      session.stringIsChannelName(channelName),
		      let channel = session.findConversationOrCreate(channelName)
		else { return }
		session.join(channel)
		mainWindow.select(channel)
	}

	// MARK: - Channel mode commands

	@objc func showChannelMaskList(_: Any?) {
		showModeList(maskKind: .ban)
	}

	@objc func showChannelBanExceptionList(_: Any?) {
		showModeList(maskKind: .banException)
	}

	@objc func showChannelInviteExceptionList(_: Any?) {
		showModeList(maskKind: .inviteException)
	}

	@objc func showChannelQuietList(_: Any?) {
		showModeList(maskKind: .quiet)
	}

	/// One ticked item per mode, so the command says which way it is about to
	/// go.
	@objc func toggleChannelModerationMode(_: Any?) {
		sendMode("m", set: context.channelModeIsSet("m") == false)
	}

	@objc func toggleChannelInviteMode(_: Any?) {
		sendMode("i", set: context.channelModeIsSet("i") == false)
	}

	/// Opens the list's window, which asks the server for its entries.
	private func showModeList(maskKind: ChannelMaskKind) {
		guard let session = context.selectedSession, let channel = context.selectedConversation,
		      session.isLoggedIn, channel.isChannel
		else { return }
		services.channelMaskList.open(maskKind: maskKind, in: channel)
	}

	private func sendMode(_ symbol: String, set: Bool) {
		guard isRunning, let session = context.selectedSession, let channel = context.selectedConversation,
		      ChannelActionPermissions(channel: channel, session: session).canChangeModes
		else { return }
		session.sendModes("\(set ? "+" : "-")\(symbol)", withParametersString: nil, inChannelNamed: channel.name)
	}
}
