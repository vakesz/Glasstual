// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// Which theme the transcript draws with: the colour preset, its name and font,
/// and the commands that import, export and reset it.
struct TranscriptThemeSection: View {
	let model: SettingsModel
	@State private var confirmsThemeReset = false
	@State private var confirmsPresetReplace = false
	@State private var pendingPreset: TranscriptThemePreset?

	var body: some View {
		Section {
			if model.themeStore.newerStoredVersion != nil {
				newerThemeRow
			}
			presetRow
			if model.hasCustomPalette {
				LabeledContent {
					SettingsCommittedField(title: .TranscriptTheme.themeName, value: themeName)
				} label: {
					Text(.TranscriptTheme.themeName)
				}
			}
			fontRow
			fileRow
		} header: {
			Text(.TranscriptTheme.transcriptTheme)
		} footer: {
			Text(.TranscriptTheme.themeFooter)
		}
	}

	/// Shown while the stored theme is one this build cannot read, because
	/// nothing changed below is saved until it is replaced.
	private var newerThemeRow: some View {
		VStack(alignment: .leading, spacing: UISpacing.regular) {
			ValidationMessageLabel(String(localized: .TranscriptTheme.newerThemeNotice))
			Button(.TranscriptTheme.replaceSavedTheme) {
				SettingsEditingSession.shared.finishEditing()
				model.themeStore.replaceNewerStoredTheme()
			}
		}
	}

	// MARK: - Preset

	/// The shipped theme whose colours are in use, or the row saying they are
	/// a customization. A menu rather than a picker: a picker needs a
	/// selection the customized colours cannot give it.
	private var presetRow: some View {
		LabeledContent {
			Menu {
				ForEach(TranscriptThemePreset.allCases) { preset in
					Button(preset.displayTitle) {
						requestPreset(preset)
					}
					.accessibilityIdentifier(AccessibilityIdentifier.settingsThemePreset(preset.rawValue))
				}
			} label: {
				Text(currentPresetName)
			}
			.accessibilityIdentifier(AccessibilityIdentifier.settingsThemePreset)
			.confirmationDialog(
				Text(pendingPresetTitle),
				isPresented: $confirmsPresetReplace,
				presenting: pendingPreset
			) { preset in
				Button(preset.displayTitle, role: .destructive) {
					model.applyTranscriptPreset(preset)
				}
				Button(PromptStrings.Action.cancel, role: .cancel) {}
			} message: { _ in
				Text(.TranscriptTheme.replaceThemeColorsBody)
			}
		} label: {
			Text(.TranscriptTheme.theme)
		}
	}

	/// Applies `preset`, asking first when the colours in use are the reader's
	/// own, which the preset would replace for good.
	private func requestPreset(_ preset: TranscriptThemePreset) {
		guard model.hasCustomPalette else {
			model.applyTranscriptPreset(preset)
			return
		}
		pendingPreset = preset
		confirmsPresetReplace = true
	}

	private var pendingPresetTitle: String {
		guard let preset = pendingPreset else { return "" }
		return String(localized: .TranscriptTheme.replaceThemeConfirmation(preset.displayTitle))
	}

	/// Lines and Bubbles share one palette, so the layout says which of the two
	/// is in use.
	private var currentPresetName: String {
		let theme = model.transcriptTheme
		if theme.palette == TranscriptTheme.lines.palette {
			return switch theme.layout {
			case .lines: String(localized: .TranscriptTheme.lines)
			case .bubbles: String(localized: .TranscriptTheme.bubbles)
			}
		}
		if let preset = TranscriptThemePreset.allCases.first(where: { $0.theme().palette == theme.palette }) {
			return preset.displayTitle
		}
		return String(localized: .TranscriptTheme.customTheme)
	}

	// MARK: - Name and font

	/// A theme with an empty name is rejected, so a blank entry restores the
	/// stored one rather than being written.
	private var themeName: SettingsFieldValue {
		SettingsFieldValue(
			text: { model.transcriptTheme.name },
			write: { newValue in
				let name = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
				guard name.isEmpty == false, name != model.transcriptTheme.name else { return true }
				return model.updateTheme { $0.name = name }
			}
		)
	}

	private var fontRow: some View {
		LabeledContent {
			HStack(spacing: UISpacing.regular) {
				Text(.Settings.styleFontDescription(
					TranscriptFontChoice.displayName(for: model.transcriptTheme.fontName),
					Double(model.transcriptTheme.fontSize)
						.formatted(.number.precision(.fractionLength(0 ... 1)))
				))
				.foregroundStyle(.secondary)
				Button(.Settings.styleFontChange) { model.selectTranscriptFont() }
					.accessibilityIdentifier(AccessibilityIdentifier.settingsTranscriptFont)
			}
		} label: {
			Text(.Settings.styleFontLabel)
		}
	}

	// MARK: - Import, export and reset

	private var fileRow: some View {
		HStack {
			Button(.TranscriptTheme.importTheme) { model.importTranscriptTheme() }
			Button(.TranscriptTheme.exportTheme) { model.exportTranscriptTheme() }
			Spacer()
			Button(.Settings.restoreDefaults) {
				confirmResetTranscriptTheme()
			}
			.help(Text(.Settings.interfaceResetThemeConfirmation))
			.confirmationDialog(
				Text(.Settings.interfaceResetThemeConfirmation),
				isPresented: $confirmsThemeReset
			) {
				Button(.Settings.interfaceResetToDefaults, role: .destructive) {
					model.resetTranscriptTheme()
				}
				Button(PromptStrings.Action.cancel, role: .cancel) {}
			} message: {
				Text(.Settings.interfaceResetThemeConfirmationBody)
			}
		}
	}

	/// A customised theme cannot be brought back once it is replaced, so the
	/// reset asks first; a theme still at its defaults has nothing to lose.
	private func confirmResetTranscriptTheme() {
		guard model.hasCustomTranscriptTheme else {
			model.resetTranscriptTheme()
			return
		}

		confirmsThemeReset = true
	}
}
