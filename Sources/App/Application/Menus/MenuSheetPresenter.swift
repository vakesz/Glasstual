// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** The sheets a menu command raises, and what each one does with what it was
 given.

 Every entry point takes what it acts on rather than reading the selection: the
 command decides whether it can act -- see the ordering below -- and this puts
 the sheet on screen. A sheet reports what the person accepted through a closure
 it was built with, so the command and its answer are written together.

 The window is read for each sheet rather than held, because the menus exist
 before the main window does. */
@MainActor
struct MenuSheetPresenter {
	let services: AppServices

	/** The launch sequence every sheet command shares.

	 The sheet already on screen comes down first, and only then is the new one
	 built and attached to the window. Each command checks it can act before it
	 gets here: the other order dismissed an unrelated sheet, and the edits in
	 it, for a command that then did nothing. `start` is the sheet's own entry
	 point, because each one opens with what it needs rather than with a shared
	 signature. */
	private func present<Sheet: SheetSession>(
		_ make: @autoclosure () -> Sheet,
		start: (Sheet) -> Void
	) {
		guard let window else { return }
		window.sheetModel.dismissPresentedSheet()
		let sheet = make()
		sheet.window = window
		start(sheet)
	}

	private var window: MainWindow? {
		services.mainWindow
	}

	/** Opens `request` as a command in the message field, when the reader chose
	 the conversation and there is a conversation to type it in. `false` leaves
	 the caller to open the sheet. */
	private func opensAsCommand(_ request: EditorRequest) -> Bool {
		guard let window, window.selectedItem != nil,
		      case let .prefill(command, selection) = EditorRouting.route(request, style: SettingsKeys.Interaction.style.value)
		else { return false }
		window.prefillInput(command, selecting: selection)
		return true
	}

	/** Opens the Server Properties window, on an existing connection or on a
	 new one. The window is not a sheet, so whatever sheet the main window is
	 showing stays where it is. */
	func presentServerProperties(
		for session: ServerSession?,
		at destination: ServerPropertiesDestination = .default
	) {
		if session == nil, case .default = destination, opensAsCommand(.newServer) {
			return
		}
		if session != nil, opensServerPropertiesAsCommand(at: destination) {
			return
		}
		/* The address book is a window of its own: Window ▸ People. */
		if let session, let request = AddressBookDestination(destination) {
			services.addressBooks.open(for: session, request: request.editRequest)
			return
		}
		services.serverProperties.open(for: session)
	}

	/// The conversation's way into the connection sheet: `/serverconfig`, or
	/// `/ignore` for the address book.
	private func opensServerPropertiesAsCommand(at destination: ServerPropertiesDestination) -> Bool {
		switch destination {
		case .default:
			opensAsCommand(.serverProperties)
		case let .newIgnoreEntry(hostmask):
			opensAsCommand(.ignore(mask: hostmask?.isEmpty == false ? hostmask : nil))
		case .addressBook:
			opensAsCommand(.ignore(mask: nil))
		case let .editIgnoreEntry(entry):
			opensAsCommand(.ignore(mask: entry.hostmask))
		}
	}

	/// Opens the channel sheet, on an existing channel or on a new one for
	/// `session`. Adding a channel in the conversation style puts `/join` in
	/// the message field instead.
	func presentChannelProperties(for channel: Conversation?, on session: ServerSession?) {
		if channel == nil, session != nil, opensAsCommand(.addChannel) {
			return
		}
		let editor = services.configurationEditor
		let dependencies = ChannelPropertiesDependencies(
			prompts: services.prompts,
			credentials: services.chatServices.credentialPersistence,
			saves: services.settingsSaves
		)
		let save: (ConversationConfig) -> Void = { [weak session, weak channel] config in
			guard let session else { return }
			if let channel {
				editor.apply(channel: config, to: channel)
			} else {
				editor.add(channel: config, to: session)
			}
		}
		if let channel, opensAsCommand(.channelProperties(channel: channel.name)) {
			return
		}
		present(channel.map { ChannelPropertiesSheet(channel: $0, dependencies: dependencies, onSave: save) }
			?? ChannelPropertiesSheet(
				config: nil,
				onSession: session,
				siblingNames: ChannelPropertiesSheet.siblingNames(
					in: session?.config.conversationList ?? [],
					excluding: nil
				),
				dependencies: dependencies,
				onSave: save
			)) { $0.startSheet() }
	}

	func presentChannelTopic(for channel: Conversation) {
		guard ChannelActionPermissions(channel: channel, session: channel.associatedSession).canModifyTopic else { return }
		if opensAsCommand(.topic(channel: channel.name, current: channel.topic ?? "")) {
			return
		}
		present(ChannelTopicSheet(channel: channel) { [weak channel] topic in
			guard let channel, let session = channel.associatedSession,
			      ChannelActionPermissions(channel: channel, session: session).canModifyTopic
			else { return }
			session.sendTopic(to: topic, in: channel)
		}) { $0.startSheet() }
	}

	func presentChannelModes(for channel: Conversation) {
		guard ChannelActionPermissions(channel: channel, session: channel.associatedSession).canChangeModes else { return }
		if opensAsCommand(.modes(channel: channel.name)) {
			return
		}
		present(ChannelModesSheet(channel: channel) { [weak channel] modes in
			guard let channel, let session = channel.associatedSession,
			      ChannelActionPermissions(channel: channel, session: session).canChangeModes,
			      let changes = channel.modeInfo?.changeGroups(for: modes),
			      changes.isEmpty == false
			else { return }
			session.sendModes(changes, inChannelNamed: channel.name)
		}) { $0.startSheet() }
	}

	/// Invites `nicknames` to one of `channels`, which are the other channels the
	/// connection is in.
	func presentChannelInvite(for nicknames: [String], on session: ServerSession, to channels: [String]) {
		if opensAsCommand(.invite(nicknames: nicknames)) {
			return
		}
		present(ChannelInviteSheet(nicknames: nicknames, on: session) { [weak session] channelName in
			guard let session, session.isLoggedIn else { return }
			for nickname in nicknames {
				session.sendInvite(to: nickname, toJoinChannelNamed: channelName)
			}
		}) { $0.start(withChannels: channels) }
	}

	func presentNicknameChange(for session: ServerSession) {
		if opensAsCommand(.nickname(current: session.userNickname)) {
			return
		}
		present(ServerNicknameChangeSheet(session: session) { [weak session] nickname in
			guard let session, session.isConnected else { return }
			session.changeNickname(nickname)
		}) { $0.startSheet() }
	}

	func presentSASLSignIn(for session: ServerSession) {
		if opensAsCommand(.saslSignIn) {
			return
		}
		present(SASLSignInSheet(session: session)) { $0.startSheet() }
	}

	/// Registers an account on `session`, connecting first when it is not.
	func presentAccountRegistration(for session: ServerSession) {
		if opensAsCommand(.registerAccount) {
			return
		}
		present(AccountRegistrationSheet(session: session)) { $0.startSheet() }
	}

	func presentNicknameColor(for nickname: String) {
		if opensAsCommand(.nicknameColor(nickname: nickname)) {
			return
		}
		let editor = services.configurationEditor
		present(NicknameColorSheet(nickname: nickname, theme: services.theme) {
			editor.nicknameColorsChanged()
		}) { $0.startSheet() }
	}
}
