// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

// MARK: - Sheets, panels and windows

/* Each command checks it can act before ``MenuSheetPresenter`` takes down the
 sheet already on screen. The other order dismissed an unrelated sheet, and the
 edits in it, for a command that then did nothing. */

extension MenuActionController {
	@objc func showChannelPropertiesSheet(_: Any?) {
		guard let channel = context.selectedConversation, channel.isChannel else { return }
		sheets.presentChannelProperties(for: channel, on: channel.associatedSession)
	}

	@objc func memberSendInvite(_ sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender),
		      target.session.isLoggedIn, target.conversation.isChannel, target.conversation.isActive,
		      target.nicknames.isEmpty == false
		else { return }
		context.deselectMembers(for: sender)
		let channels = target.session.conversationList.compactMap { channel in
			channel !== target.conversation && channel.isChannel ? channel.name : nil
		}
		guard channels.isEmpty == false else { return }
		sheets.presentChannelInvite(for: target.nicknames, on: target.session, to: channels)
	}

	/// Window ▸ People: the selected server's ignored and tracked people, in a
	/// window of their own.
	@objc func showAddressBook(_: Any?) {
		guard let session = context.selectedSession else { return }
		services.addressBooks.open(for: session)
	}

	@objc func showOnboardingWindow(_: Any?) {
		mainWindow.sheetModel.dismissPresentedSheet()
		services.scenes.open(ApplicationSceneID.onboarding)
	}

	@objc func showAboutWindow(_: Any?) {
		NSApp.orderFrontStandardAboutPanel(options: [.credits: AboutCredits.make()])
		NSApp.activate()
	}

	@objc func showServerPropertiesSheet(_: Any?) {
		presentServerPropertiesForSelectedSession(at: .default)
	}

	/// A window rather than a sheet: the matches exist to jump into the
	/// transcript with, and the window stays up for the next one.
	@objc func showScrollbackSearch(_: Any?) {
		services.scrollbackSearch.open()
	}

	@objc func showTranscriptLogViewer(_: Any?) {
		services.transcriptLogViewer.open()
	}

	/// A window rather than a sheet: the list exists to jump into the transcript
	/// with, and a sheet had to be dismissed to get there and reopened for the
	/// next highlight.
	@objc func showHighlightLog(_: Any?) {
		guard let session = context.selectedSession else { return }
		services.highlightLogs.open(for: session)
	}

	@objc func showChannelModifyTopicSheet(_: Any?) {
		guard let channel = context.selectedConversation,
		      ChannelActionPermissions(channel: channel, session: context.selectedSession).canModifyTopic
		else { return }
		sheets.presentChannelTopic(for: channel)
	}

	@objc func showChannelModifyModesSheet(_: Any?) {
		guard let channel = context.selectedConversation,
		      ChannelActionPermissions(channel: channel, session: context.selectedSession).canChangeModes
		else { return }
		sheets.presentChannelModes(for: channel)
	}

	@objc func showChannelSpotlightWindow(_: Any?) {
		services.channelSpotlight.open()
	}

	@objc func showServerChangeNicknameSheet(_: Any?) {
		guard let session = context.selectedSession, session.isLoggedIn else { return }
		sheets.presentNicknameChange(for: session)
	}

	@objc func showSASLSignInSheet(_: Any?) {
		guard let session = context.selectedSession, session.sasl.canBeginReauthentication else { return }
		sheets.presentSASLSignIn(for: session)
	}

	@objc func showRegisterAccountSheet(_: Any?) {
		guard let session = context.selectedSession, session.accountRegistration.availability.isAvailable else { return }
		sheets.presentAccountRegistration(for: session)
	}

	@objc func showSettingsWindow(_: Any?) {
		services.scenes.openSettings(.default)
	}

	/// Swift-only: the notification the alert answers carries no menu item.
	func showNotificationSettings() {
		services.scenes.openSettings(.notifications)
	}

	@objc func showFileTransfersWindow(_: Any?) {
		services.fileTransfers.present()
	}

	/// Named for its argument so that the member-list menu can own the plain
	/// `memberChangeColor:` selector.
	func showNicknameColorSheet(for nickname: String) {
		guard context.selectedSession != nil else { return }
		sheets.presentNicknameColor(for: nickname)
	}

	private func presentServerPropertiesForSelectedSession(at destination: ServerPropertiesDestination) {
		guard let session = context.selectedSession else { return }
		sheets.presentServerProperties(for: session, at: destination)
	}
}
