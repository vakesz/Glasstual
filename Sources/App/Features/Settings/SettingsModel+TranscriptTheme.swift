// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/// Reads a document the user chose off the main actor, bounded exactly like an
/// imported configuration.
nonisolated enum SettingsDocumentReader {
	@concurrent
	static func read(from url: URL) async throws -> Data {
		try SettingsArchive.readData(from: url)
	}
}

/// The transcript theme the Style pane edits: presets, the font, and the theme
/// files it reads and writes.
extension SettingsModel {
	/// Whether the colours in use are no shipped theme's, so a preset would
	/// replace something that cannot be brought back.
	var hasCustomPalette: Bool {
		TranscriptThemePreset.allShippedThemes.contains { $0.palette == transcriptTheme.palette } == false
	}

	/// Whether the theme differs from every shipped one in more than its name,
	/// so a reset would lose a choice the reader made.
	var hasCustomTranscriptTheme: Bool {
		var theme = transcriptTheme
		return TranscriptThemePreset.allShippedThemes.contains { shipped in
			theme.name = shipped.name
			return theme == shipped
		} == false
	}

	/// Applies an edit to the theme, and reports whether the theme accepted it.
	@discardableResult
	func updateTheme(_ update: (inout TranscriptTheme) -> Void) -> Bool {
		var changed = themeStore.theme
		update(&changed)

		guard themeStore.apply(changed) else {
			report(String(localized: .TranscriptTheme.invalidValues), from: .applyTranscriptTheme)
			return false
		}
		return true
	}

	func importTranscriptTheme() {
		fileRequest.present(.transcriptTheme)
	}

	func exportTranscriptTheme() {
		SettingsEditingSession.shared.finishEditing()
		do {
			exportedThemeData = try themeStore.exportTheme()
			exportedThemeFilename = "\(themeStore.name).plist"
		} catch {
			report(error, from: .exportTranscriptTheme)
		}
	}

	func resetTranscriptTheme() {
		SettingsEditingSession.shared.finishEditing()
		cancelThemeImport()
		themeStore.reset()
	}

	/// Puts a shipped preset's colours and name on the stored theme, which
	/// keeps its own layout, font, spacing and formats. The caller confirms
	/// first when the colours in use are the reader's own.
	func applyTranscriptPreset(_ preset: TranscriptThemePreset) {
		SettingsEditingSession.shared.finishEditing()
		cancelThemeImport()
		_ = themeStore.apply(preset.applying(to: themeStore.theme))
	}

	/// Opens the system Fonts panel on the transcript font. Every font the
	/// reader picks there is applied as it is picked, as in TextEdit.
	func selectTranscriptFont() {
		SettingsEditingSession.shared.finishEditing()
		fontPanel.present(selecting: themeStore.font) { [weak self] font in
			self?.applyTranscriptFont(font)
		}
	}

	func applyTranscriptFont(_ font: NSFont) {
		let choice = TranscriptFontChoice(font)
		updateTheme {
			$0.fontName = choice.name
			$0.fontSize = choice.size
		}
	}

	/** A chosen theme is arbitrary user input of arbitrary size.

	 The read runs off the main actor under the same regular-file check and
	 16 MB cap an imported configuration gets, and takes its own
	 security-scoped access. */
	func importTranscriptTheme(from url: URL) {
		SettingsEditingSession.shared.finishEditing()
		cancelThemeImport()
		themeImportTask = Task { [weak self, readThemeDocument] in
			defer {
				if !Task.isCancelled {
					self?.themeImportTask = nil
				}
			}
			do {
				let data = try await readThemeDocument(url)
				try Task.checkCancellation()
				try self?.themeStore.importTheme(from: data)
			} catch {
				guard !Task.isCancelled, !(error is CancellationError) else { return }
				self?.report(error, from: .importTranscriptTheme)
			}
		}
	}

	func cancelThemeImport() {
		themeImportTask?.cancel()
		themeImportTask = nil
	}

	func completeExport(_ result: Result<URL, any Error>) {
		exportedThemeData = nil
		if case let .failure(error) = result, (error as? CocoaError)?.code != .userCancelled {
			report(error, from: .exportTranscriptTheme)
		}
	}
}
