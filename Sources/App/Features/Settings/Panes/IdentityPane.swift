// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Identity row: who a new connection says the user is, and the reasons an
/// operator's commands carry by default.
struct IdentityPane: View {
	let model: SettingsModel

	var body: some View {
		Section {
			identityField(SettingsKeys.Identity.nickname, rule: .nickname, rejection: .CommonErrors.nicknameInvalid)
			identityField(
				SettingsKeys.Identity.awayNickname,
				rule: .optionalNickname,
				rejection: .CommonErrors.nicknameInvalid
			)
			identityField(SettingsKeys.Identity.username, rule: .username, rejection: nil)
			identityField(SettingsKeys.Identity.realName, rule: .realName, rejection: .CommonErrors.realNameInvalid)
		} header: {
			Text(SettingsPane.defaultIdentity.title)
		} footer: {
			Text(.Settings.defaultIdentityNote)
		}

		Section {
			SettingsTextRow(SettingsKeys.Commands.irCopKillMessage)
			SettingsTextRow(SettingsKeys.Commands.irCopGlineMessage, note: .Settings.ircopIncludesBanLength)
			SettingsTextRow(SettingsKeys.Commands.irCopShunMessage, note: .Settings.ircopIncludesBanLength)
		} header: {
			Text(SettingsPane.defaultIRCopMessages.title)
		}
	}

	private func identityField(
		_ key: SettingsKey<String>,
		rule: IdentityFieldRule,
		rejection: LocalizedStringResource?
	) -> some View {
		LabeledContent {
			SettingsCommittedField(
				title: key.title,
				value: model.settings.identityField(for: key, rule: rule),
				rejectionMessage: rejection,
				prompt: .Settings.defaultIdentityOptional
			)
			.accessibilityIdentifier(AccessibilityIdentifier.settingsField(key.name))
		} label: {
			Text(key.title)
		}
	}
}
