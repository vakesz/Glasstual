// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

// MARK: - Server commands

extension MenuActionController {
	/// Nothing may act on the sidebar once the application has begun shutting
	/// down.
	var isRunning: Bool {
		services.applicationState?.applicationIsTerminating == false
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
		services.serverChannelLists.openChannelList(for: session)
	}

	@objc func addServer(_: Any?) {
		guard isRunning else { return }
		sheets.presentServerProperties(for: nil)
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
		services.prompts.present(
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
		services.prompts.present(
			Self.deleteServerRequest(name: session.name, body: body),
			about: session.promptScope(boundToConnection: false, revealsMainWindow: false),
			completion: completion
		)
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
}
