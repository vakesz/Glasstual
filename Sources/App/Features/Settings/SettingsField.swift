// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// Validates when editing ends so incomplete input, such as `2` on the way to `2000`, remains editable.
struct SettingsCommittedField: View {
	let title: LocalizedStringResource
	let value: SettingsFieldValue
	/// Shown when validation rejects the last entry and `value` gives no reason.
	var rejectionMessage: LocalizedStringResource?
	/// Shown while the field is empty.
	var prompt: LocalizedStringResource?

	@State private var draft = SettingsFieldDraft()

	var body: some View {
		SettingsCommittedInput(
			title: title,
			value: value,
			rejectionMessage: rejectionMessage,
			prompt: prompt,
			draft: $draft
		)
	}
}

/// A form row for text the key sends to a server or to other people, under the
/// name the key declares.
struct SettingsTextRow: View {
	let key: SettingsKey<String>
	let note: LocalizedStringResource?

	init(_ key: SettingsKey<String>, note: LocalizedStringResource? = nil) {
		self.key = key
		self.note = note
	}

	var body: some View {
		LabeledContent {
			SettingsCommittedField(title: key.title, value: ObservableSettings.shared.textField(for: key))
		} label: {
			Text(key.title)

			if let note {
				Text(note)
			}
		}
	}
}

/// A standalone field owns its draft, while a combo shares its draft with
/// the preset menu. Both use the same completion and rejection behavior.
private struct SettingsCommittedInput: View {
	let title: LocalizedStringResource
	let value: SettingsFieldValue
	let rejectionMessage: LocalizedStringResource?
	var prompt: LocalizedStringResource?
	@Binding var draft: SettingsFieldDraft
	@Environment(SettingsEditingSession.self) private var editing
	@FocusState private var isFocused: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: UISpacing.tight) {
			TextField("", text: Binding(get: { draft.displayed(value.text()) }, set: edit), prompt: prompt.map { Text($0) })
				.labelsHidden()
				.accessibilityLabel(Text(title))
				.focused($isFocused)
				.onSubmit(finishEditing)
				.onChange(of: isFocused) { _, hasFocus in
					if hasFocus == false {
						finishEditing()
					}
				}
				// A pane can leave the hierarchy before focus changes are delivered.
				.onDisappear(perform: finishEditing)

			if let refused = draft.rejectedText, let reason = value.rejection(refused) ?? rejectionMessage {
				ValidationMessageLabel(String(localized: reason))
			}
		}
	}

	private func edit(_ text: String) {
		editing.track(draft.identifier) { draft.commit(to: value) }
		draft.edit(text)
	}

	private func finishEditing() {
		editing.finishEditing(for: draft.identifier)
	}
}

/// An editable field with a preset menu.
struct SettingsComboField: View {
	private enum Storage {
		/// Every keystroke is stored.
		case live(Binding<String>)
		/// Store the value when editing ends.
		case committed(SettingsFieldValue, rejectionMessage: LocalizedStringResource?)
	}

	let title: LocalizedStringResource
	let presets: [String]
	private let storage: Storage
	@Environment(SettingsEditingSession.self) private var editing
	@State private var draft = SettingsFieldDraft()

	init(title: LocalizedStringResource, presets: [String], text: Binding<String>) {
		self.title = title
		self.presets = presets
		storage = .live(text)
	}

	init(
		title: LocalizedStringResource,
		presets: [String],
		value: SettingsFieldValue,
		rejectionMessage: LocalizedStringResource? = nil
	) {
		self.title = title
		self.presets = presets
		storage = .committed(value, rejectionMessage: rejectionMessage)
	}

	var body: some View {
		HStack(spacing: UISpacing.regular) {
			switch storage {
			case let .live(text):
				TextField("", text: text)
					.labelsHidden()
					.accessibilityLabel(Text(title))
			case let .committed(value, rejectionMessage):
				SettingsCommittedInput(title: title, value: value, rejectionMessage: rejectionMessage, draft: $draft)
			}

			Menu {
				ForEach(presets, id: \.self) { preset in
					Button(preset) {
						choose(preset)
					}
				}
			} label: {
				Label {
					Text(.Settings.comboPresetsHelp)
				} icon: {
					Image(systemName: "chevron.up.chevron.down")
				}
			}
			.labelStyle(.iconOnly)
			.menuStyle(.borderlessButton)
			.menuIndicator(.hidden)
			.fixedSize()
			.accessibilityLabel(Text(title))
			.help(Text(.Settings.comboPresetsHelp))
		}
	}

	private func choose(_ preset: String) {
		switch storage {
		case let .live(text): text.wrappedValue = preset
		case let .committed(value, _):
			draft.choose(preset, for: value)
			editing.finishEditing(for: draft.identifier)
		}
	}
}
