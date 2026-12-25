// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

@MainActor
final class ChannelPropertiesSheet: SheetSession, ChannelScoped {
	private(set) var session: ServerSession?
	private(set) var channel: Conversation?
	private(set) var sessionId: String?
	private(set) var channelId: String?

	let model: ChannelPropertiesModel
	private let notifications = NotificationSubscriptions()
	private let prompts: PromptRouter
	var credentialPersistence: KeychainPersistence
	var settingsSaves: ServerConfigSaveQueue

	/// What the sheet reports when the person accepts it.
	private let onSave: (ConversationConfig) -> Void
	/** Whether accepting the sheet writes the channel key to the keychain.

	 A channel editor raised from the connection sheet is part of that sheet's
	 pending edit, so the parent writes both at once when it is accepted. */
	private let savesCredentials: Bool

	init(
		channel: Conversation,
		dependencies: ChannelPropertiesDependencies,
		onSave: @escaping (ConversationConfig) -> Void
	) {
		prompts = dependencies.prompts
		credentialPersistence = dependencies.credentials
		settingsSaves = dependencies.saves
		session = channel.associatedSession
		sessionId = channel.associatedSession?.uniqueIdentifier
		self.channel = channel
		channelId = channel.uniqueIdentifier
		model = ChannelPropertiesModel(
			config: channel.config,
			session: channel.associatedSession,
			siblingNames: Self.siblingNames(
				in: channel.associatedSession?.config.conversationList ?? [],
				excluding: channel.uniqueIdentifier
			)
		)
		self.onSave = onSave
		savesCredentials = true
		super.init(window: nil)
		installSheet()
		observeConfigurationChanges()
	}

	init(
		config: ConversationConfig?,
		onSession session: ServerSession?,
		siblingNames: [String] = [],
		savesCredentials: Bool = true,
		dependencies: ChannelPropertiesDependencies,
		onSave: @escaping (ConversationConfig) -> Void
	) {
		prompts = dependencies.prompts
		credentialPersistence = dependencies.credentials
		settingsSaves = dependencies.saves
		self.session = session
		sessionId = session?.uniqueIdentifier
		model = ChannelPropertiesModel(config: config ?? ConversationConfig(), session: session, siblingNames: siblingNames)
		self.onSave = onSave
		self.savesCredentials = savesCredentials
		super.init(window: nil)
		installSheet()
	}

	/// The names of the other channels in `list`, which a channel's own name
	/// must not repeat.
	static func siblingNames(in list: [ConversationConfig], excluding uniqueIdentifier: String?) -> [String] {
		list.filter { $0.uniqueIdentifier != uniqueIdentifier }.map(\.name)
	}

	private func installSheet() {
		let rootView = ChannelPropertiesView(
			model: model,
			submit: { [weak self] in self?.submit() },
			cancel: { [weak self] in self?.cancel() }
		)
		setContent(rootView)
	}

	/// Whether the question about a change made elsewhere is up.
	private var isAskingToReload = false

	override func submit() {
		guard !model.isSaving, model.validateForSubmission() else { return }
		let submitted = model.submittedConfig
		guard savesCredentials else {
			finishSaving(submitted)
			return
		}
		model.isSaving = true
		settingsSaves.submit { [self] in
			let edits = submitted.pendingKeychainEdits
			if let error = await KeychainReadError.blocking(edits, read: model.readSecrets) {
				model.isSaving = false
				model.readSecretKeyAgain()
				askToSaveAgain(after: error)
				return false
			}
			let write = credentialPersistence.enqueue(edits, retainsFailureForTermination: false)
			do {
				try await write.value
				var saved = submitted
				saved.acknowledgeKeychainEdits(edits)
				session?.sessionCredentials.apply(edits)
				finishSaving(saved)
				return true
			} catch {
				model.isSaving = false
				KeychainAlerts.showFailure(error, through: prompts)
				return false
			}
		}
	}

	/// Nothing was written, because the keychain would not say what the key
	/// would replace. The edits stay, and Try Again saves them.
	private func askToSaveAgain(after error: KeychainReadError) {
		prompts.present(error.alert(body: error.saveFailureMessage)) { [weak self] outcome in
			guard outcome.response == .default else { return }
			self?.submit()
		}
	}

	private func finishSaving(_ submitted: ConversationConfig) {
		model.isSaving = false
		removeConfigurationObserver()
		model.config = submitted
		onSave(submitted)
		super.submit()
	}

	override func cancel() {
		guard !model.isSaving else { return }
		removeConfigurationObserver()
		super.cancel()
	}

	private func observeConfigurationChanges() {
		guard let channel else { return }
		notifications.observe(ConversationConfigWasUpdated.self, of: channel) { [weak self] message in
			self?.underlyingConfigurationChanged(message)
		}
	}

	private func removeConfigurationObserver() {
		notifications.cancelAll()
	}

	/// The question asked when the channel was reconfigured elsewhere.
	/// Reloading throws the edits away, so it is destructive and no button is
	/// on Return.
	static var configurationChangedRequest: AlertRequest {
		AlertRequest(
			title: String(localized: .ChannelProperties.thisChannelsConfigurationHasChangedDo),
			body: String(localized: .ChannelProperties.youWillLooseUnsavedChangesIf),
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: String(localized: .ChannelProperties.reloadButton),
			destructiveButton: .alternate,
			cancelButton: .default
		)
	}

	/** The channel was reconfigured from somewhere else while the sheet is open.

	 The sheet follows when there is nothing to lose and asks when there is. The
	 question attaches to the window this sheet is on, over the edits it is
	 about, and one is enough however often the channel changes while it is up:
	 the answer applies to what the channel holds then. */
	private func underlyingConfigurationChanged(_ message: ConversationConfigWasUpdated) {
		let channel = message.subject
		guard isAskingToReload == false else { return }
		model.followMute(of: channel.config)
		switch model.outsideChange(to: channel.config) {
		case .ignore:
			break
		case .follow:
			model.replace(with: channel.config)
		case .ask:
			isAskingToReload = true
			prompts.present(Self.configurationChangedRequest) { [weak self] outcome in
				guard let self else { return }
				isAskingToReload = false
				if outcome.response == .alternate {
					model.replace(with: channel.config)
				} else {
					model.keepEdits(over: channel.config)
				}
			}
		}
	}

	override func sheetDidEnd() {
		removeConfigurationObserver()
	}
}
