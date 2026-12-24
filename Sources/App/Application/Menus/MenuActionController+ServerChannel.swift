// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

private enum MenuServerSuppressionKey: String {
	case deleteChannel = "Delete Channel"
}

// MARK: - Server and channel commands

extension MenuActionController {
	@objc func toggleFavorite(_: Any?) {
		guard isRunning, let conversation = context.selectedConversation else { return }
		mainWindow.sidebar.toggleFavorite(conversation)
		chatSession?.save()
	}

	@objc func connect(_: Any?) {
		connect(bypassingProxy: false)
	}

	@objc func connectBypassingProxy(_: Any?) {
		connect(bypassingProxy: true)
	}

	@objc func disconnect(_: Any?) {
		guard isRunning, let session = context.selectedSession,
		      MenuServerActionRules(session: session).canDisconnect
		else { return }
		session.quit()
	}

	@objc func cancelReconnection(_: Any?) {
		guard isRunning, let session = context.selectedSession,
		      MenuServerActionRules(session: session).canCancelReconnect
		else { return }
		session.cancelReconnect()
	}

	@objc func showServerChannelList(_: Any?) {
		guard isRunning, let session = context.selectedSession, session.isLoggedIn else { return }
		AppServices.serverChannelLists.openChannelList(for: session)
	}

	@objc func addServer(_: Any?) {
		guard isRunning else { return }
		MenuSheetPresenter.presentServerProperties(for: nil)
	}

	@objc func duplicateServer(_: Any?) {
		guard let session = context.selectedSession else { return }
		duplicate(session)
	}

	/// Copies a server with its secrets. Nothing is created when one of them
	/// cannot be read; the user is asked whether to try again.
	func duplicate(_ session: ServerSession) {
		guard isRunning, session.isBouncerNetwork == false, session.isTerminating == false else { return }

		let snapshot = session.config
		let load = session.sessionCredentials.load
		let identifier = UUID()
		serverDuplicationTasks[identifier] = Task { [weak self, weak session] in
			// Keychain I/O off the main actor; session state is re-checked after the hop.
			let result: Result<ServerConfig, any Error>
			do {
				result = try await .success(KeychainSecretLoader.duplicate(snapshot, load: load))
			} catch {
				result = .failure(error)
			}
			guard let self else { return }
			serverDuplicationTasks[identifier] = nil
			guard !Task.isCancelled, isRunning, let session, !session.isTerminating else { return }
			switch result {
			case let .success(config): addDuplicate(config)
			case let .failure(error as KeychainReadError): askToRetryDuplicating(session, after: error)
			case .failure: break
			}
		}
	}

	private func addDuplicate(_ duplicated: ServerConfig) {
		guard let chatSession else { return }
		var config = duplicated
		config.connectionName = ApplicationStrings.duplicatedName(config.connectionName)
		let newSession = chatSession.createSession(with: config)
		if newSession.config.sidebarItemExpanded {
			mainWindow.expandSession(newSession)
		}
		chatSession.save()
	}

	private func askToRetryDuplicating(_ session: ServerSession, after error: KeychainReadError) {
		let body = String(localized: .KeychainCredentials.keychainReadFailedDuplicateBody(error.localizedDescription))
		Alerts.present(
			error.alert(body: body),
			about: session.promptScope(boundToConnection: false)
		) { [weak self, weak session] answer in
			guard answer.response == .default, let self, let session else { return }
			duplicate(session)
		}
	}

	/** The confirmation before a server is deleted. Delete/Cancel, not Yes/No:
	 the default button says what it does. It is destructive, so no button is
	 on Return and Escape cancels. */
	static func deleteServerRequest(name: String, body: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.Deletion.confirmationTitle(named: name),
			body: body,
			defaultButton: PromptStrings.Action.delete,
			alternateButton: PromptStrings.Action.cancel,
			destructiveButton: .default,
			keywords: [.default: .delete, .alternate: .cancel]
		)
	}

	@objc func deleteServer(_: Any?) {
		guard isRunning, let session = context.selectedSession,
		      let chatSession,
		      MenuServerActionRules(session: session).canDeleteServer
		else { return }
		let completion: @MainActor (PromptAnswer) -> Void = { answer in
			guard answer.response == .default,
			      MenuServerActionRules(session: session).canDeleteServer
			else { return }
			chatSession.destroySessionWithBouncerNetworks(session)
			chatSession.save()
		}
		var body = PromptStrings.Deletion.warning(for: .server)
		let networks = chatSession.bouncerChildren(of: session)
		if networks.isEmpty == false {
			let names = networks.map(\.label).formatted(.list(type: .and))
			body += "\n\n" + String(localized: .Bouncer.deleteAccountNetworksNotice(names))
		}
		Alerts.present(
			Self.deleteServerRequest(name: session.name, body: body),
			about: session.promptScope(boundToConnection: false, revealsMainWindow: false),
			completion: completion
		)
	}

	@objc func joinChannel(_: Any?) {
		guard isRunning, let session = context.selectedSession, let channel = context.selectedConversation,
		      session.canJoin(channel)
		else { return }
		session.join(channel)
		mainWindow.select(channel)
	}

	/// Channel ▸ Leave and Query ▸ Close are one command: a `#channel` is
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
		MenuSheetPresenter.presentChannelProperties(for: nil, on: session)
	}

	/// The confirmation before a channel is deleted.
	static func deleteChannelRequest(name: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.Deletion.confirmationTitle(named: name),
			body: PromptStrings.Deletion.warning(for: .channel),
			defaultButton: PromptStrings.Action.delete,
			alternateButton: PromptStrings.Action.cancel,
			destructiveButton: .default,
			suppressionKey: MenuServerSuppressionKey.deleteChannel.rawValue,
			keywords: [.default: .delete, .alternate: .cancel]
		)
	}

	/// Removes the selected conversation for good. Only a `#channel` is worth
	/// confirming: anything else is closed without asking.
	@objc func deleteConversation(_: Any?) {
		guard isRunning, let conversation = context.selectedConversation, let chatSession else { return }
		if conversation.isChannel == false {
			chatSession.destroyConversation(conversation)
			chatSession.save()
			return
		}
		let completion: @MainActor (PromptAnswer) -> Void = { answer in
			guard answer.response == .default, self.isRunning else { return }
			chatSession.destroyConversation(conversation)
			chatSession.save()
		}
		let scope = conversation.associatedSession?.promptScope(
			in: conversation, boundToConnection: false, revealsMainWindow: false
		) ?? PromptScope(origin: .application, revealsMainWindow: false)
		Alerts.present(Self.deleteChannelRequest(name: conversation.name), about: scope, completion: completion)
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

	/// Nothing may act on the sidebar once the application has begun shutting
	/// down.
	private var isRunning: Bool {
		AppServices.delegate.applicationIsTerminating == false
	}

	private func connect(bypassingProxy: Bool) {
		guard isRunning, let session = context.selectedSession else { return }
		let policy = MenuServerActionRules(session: session)
		guard bypassingProxy ? policy.canConnectWithoutProxy : policy.canConnect else { return }
		if bypassingProxy {
			session.connect(.normal, bypassProxy: true)
		} else {
			session.connect()
		}
		mainWindow.expandSession(session)
	}

	// MARK: - Channel mode commands

	@objc func showChannelMaskList(_: Any?) {
		showModeList(maskKind: .ban, symbol: "+b")
	}

	@objc func showChannelBanExceptionList(_: Any?) {
		showModeList(maskKind: .banException, symbol: "+e")
	}

	@objc func showChannelInviteExceptionList(_: Any?) {
		showModeList(maskKind: .inviteException, symbol: "+I")
	}

	@objc func showChannelQuietList(_: Any?) {
		showModeList(maskKind: .quiet, symbol: "+q")
	}

	/// One ticked item per mode, so the command says which way it is about to
	/// go. It used to be two items — "Moderated" and "Unmoderated" — neither of
	/// which showed which one was in force.
	@objc func toggleChannelModerationMode(_: Any?) {
		sendMode("m", set: context.channelModeIsSet("m") == false)
	}

	@objc func toggleChannelInviteMode(_: Any?) {
		sendMode("i", set: context.channelModeIsSet("i") == false)
	}

	private func showModeList(maskKind: ChannelMaskKind, symbol: String) {
		guard let session = context.selectedSession, let channel = context.selectedConversation,
		      session.isLoggedIn, channel.isChannel
		else { return }
		AppServices.channelMaskList.open(maskKind: maskKind, in: channel)
		session.sendModes(symbol, withParametersString: nil, inChannelNamed: channel.name)
	}

	private func sendMode(_ symbol: String, set: Bool) {
		guard isRunning, let session = context.selectedSession, let channel = context.selectedConversation,
		      ChannelActionPermissions(channel: channel, session: session).canChangeModes
		else { return }
		session.sendModes("\(set ? "+" : "-")\(symbol)", withParametersString: nil, inChannelNamed: channel.name)
	}
}
