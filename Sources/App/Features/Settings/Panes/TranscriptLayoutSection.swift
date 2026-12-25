// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// How the transcript theme sets a message out: lines or bubbles, the formats
/// of the nickname and the time, and the space around them.
struct TranscriptLayoutSection: View {
	/** The default first: a preset list whose first entry is not what the app
	 ships with reads as though the shipped format were a custom one. */
	private static let nicknamePresets = [
		"%n:", "%@%n:", "%@%n", "%n: ", "%@%n: ", "(%n) ", "<%n> ", "<%@%n> ", "<%@%-9n>",
	]
	/// The default first, for the reason above: what the app ships with is
	/// `%{time}`, the hour and minute as the system's clock settings write
	/// them.
	private static let timestampPresets = [
		"%{time}", "%H:%M:%S", "[%H:%M]", "[%H:%M:%S]", "[%I:%M:%S %p]", "[%m/%d/%Y -:- %I:%M:%S %p]",
	]

	let model: SettingsModel

	var body: some View {
		Section {
			Picker(selection: themeBinding(\.layout)) {
				Text(.TranscriptTheme.lines).tag(TranscriptThemeLayout.lines)
				Text(.TranscriptTheme.bubbles).tag(TranscriptThemeLayout.bubbles)
			} label: {
				Text(.TranscriptTheme.layout)
			}
			.pickerStyle(.segmented)
			formatFields
			spacingStepper(.TranscriptTheme.lineSpacing, value: themeBinding(\.lineSpacing), in: 0 ... 16)
			spacingStepper(.TranscriptTheme.messageSpacing, value: themeBinding(\.messageSpacing), in: 0 ... 32)
			spacingStepper(.TranscriptTheme.horizontalPadding, value: themeBinding(\.horizontalPadding), in: 0 ... 48)
		} header: {
			Text(.Settings.styleHeadingLayout)
		}
	}

	@ViewBuilder
	private var formatFields: some View {
		LabeledContent {
			SettingsComboField(
				title: .Settings.styleNicknameFormatLabel,
				presets: Self.nicknamePresets,
				value: themeText(\.nicknameFormat)
			)
		} label: {
			Text(.Settings.styleNicknameFormatLabel)
			Text(.Settings.styleNicknameFormatSymbols(
				String(localized: .Settings.styleFormatSymbolsLabel),
				"%@",
				String(localized: .Settings.styleNicknameFormatSymbolMode),
				"%n",
				String(localized: .Settings.styleNicknameFormatSymbolNickname)
			))
		}

		LabeledContent {
			SettingsComboField(
				title: .Settings.styleTimestampFormatLabel,
				presets: Self.timestampPresets,
				value: themeText(\.timestampFormat)
			)
		} label: {
			Text(.Settings.styleTimestampFormatLabel)
			Text(.Settings.styleTimestampFormatNote)
		}
	}

	private func spacingStepper(
		_ label: LocalizedStringResource,
		value: Binding<Double>,
		in range: ClosedRange<Double>
	) -> some View {
		LabeledContent {
			Stepper(value: value, in: range) {
				Text(verbatim: value.wrappedValue.formatted())
			}
			.accessibilityLabel(Text(label))
		} label: {
			Text(label)
		}
	}

	/** A text field over the theme that writes when editing ends.

	 Every write re-validates, persists and republishes the whole theme to every
	 open transcript, which is too much work for each keystroke. */
	private func themeText(_ keyPath: WritableKeyPath<TranscriptTheme, String>) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { model.transcriptTheme[keyPath: keyPath] },
			write: { value in
				guard value != model.transcriptTheme[keyPath: keyPath] else { return true }
				return model.updateTheme { $0[keyPath: keyPath] = value }
			}
		)
	}

	private func themeBinding<Value>(_ keyPath: WritableKeyPath<TranscriptTheme, Value>) -> Binding<Value> {
		Binding(
			get: { model.transcriptTheme[keyPath: keyPath] },
			set: { value in model.updateTheme { $0[keyPath: keyPath] = value } }
		)
	}
}
