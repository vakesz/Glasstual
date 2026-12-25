// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerPropertiesModel {
	/** Whether there is anything Save would write that is not saved yet.

	 A new connection counts as soon as it has moved past the network list,
	 because nothing of it exists until it is saved. */
	var hasUnsavedChanges: Bool {
		if isNewServer {
			return templatePicker == nil
		}
		return editedSecretFields.isEmpty == false || savedDraft != draft
	}

	/** Records `saved` as what the window now edits from, and `edits` as what the
	 keychain now holds.

	 The fields keep what was typed, because that is what was saved; the
	 secrets typed into are no longer edits, so a second Save leaves them
	 alone. */
	func markSaved(_ saved: ServerConfig, writing edits: KeychainPersistence.Edits = [:]) {
		config = saved
		savedDraft = draft
		editedSecretFields = []
		loadedSecrets.apply(edits)
	}

	/** Takes what the connection changed about itself since the window loaded:
	 joined channels, the address book, and state the window does not edit.
	 Edits made here stay edits. */
	func rebase(onto live: ServerConfig, foldName: @escaping (String) -> String) {
		let merge = ServerConfigMerge(base: savedDraft.config, live: live, foldName: foldName)
		config = merge.rebasing(config)
		savedDraft.config = merge.rebasedBase
		if let selectedChannelID, !config.conversationList.contains(where: { $0.uniqueIdentifier == selectedChannelID }) {
			self.selectedChannelID = nil
		}
	}
}
