// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

struct CommandPaletteScene: Scene {
	let window: CommandPaletteWindow

	var body: some Scene {
		WindowGroup(
			String(localized: .CommandPalette.windowTitle),
			id: ApplicationSceneID.commandPalette,
			for: SingletonSceneValue.self
		) { _ in
			CommandPaletteSceneRoot(window: window)
				.containerBackground(.clear, for: .window)
				.toolbarVisibility(.hidden, for: .windowToolbar)
				.windowMinimizeBehavior(.disabled)
		} defaultValue: { .instance }
			.windowResizability(.contentSize)
			// A plain borderless window cannot become key, leaving search typing
			// in the message field. Keep a titled window's keyboard behavior while
			// hiding its title and letting the search content draw the background.
			.windowStyle(.hiddenTitleBar)
			.windowLevel(.floating)
			.windowBackgroundDragBehavior(.disabled)
			.defaultPosition(.center)
			.restorationBehavior(.disabled)
	}
}

private struct CommandPaletteSceneRoot: View {
	@Environment(\.dismissWindow) private var dismissWindow
	@Environment(\.controlActiveState) private var controlActiveState
	@State private var activation = CommandPaletteActivation()
	@State private var topInset: CGFloat = 0
	let window: CommandPaletteWindow

	var body: some View {
		if let model = window.current {
			CommandPaletteView(
				model: model,
				select: { model.choose($0, dismiss: dismiss) },
				close: dismiss
			)
			.background(CommandPaletteWindowGeometry(topInset: $topInset))
			.padding(.top, -topInset)
			.onDisappear {
				activation = CommandPaletteActivation()
				window.didClose()
			}
			.onChange(of: controlActiveState, initial: true) { _, state in
				guard activation.shouldDismiss(after: state) else { return }
				dismiss()
			}
		}
	}

	private func dismiss() {
		dismissWindow(id: ApplicationSceneID.commandPalette)
	}
}

/// Opening a scene can report inactive states before its window becomes key.
/// Only losing acquired keyboard focus dismisses the search.
struct CommandPaletteActivation {
	private var hasBecomeKey = false

	mutating func shouldDismiss(after state: ControlActiveState) -> Bool {
		if state == .key {
			hasBecomeKey = true
			return false
		}
		guard hasBecomeKey else { return false }
		hasBecomeKey = false
		return true
	}
}

/** What the palette's panel is built from. The panel sizes itself to its
 content, so the heights the rows are drawn at are also the heights the
 window is asked for; naming them once is what keeps the two in step.

 Every height follows from the text styles it holds,
 measured once per launch. */
enum CommandPaletteLayout {
	static let width: CGFloat = 600
	/// How many matches the panel grows to before it starts scrolling.
	static let maximumVisibleRows = 6
	/// The radius the panel's glass keeps once results open under the field,
	/// when the window around it offers no corner to be concentric with.
	static let minimumCornerRadius: CGFloat = 22

	/// One line of the field's title text and a margin above and below it.
	static let searchFieldHeight = (lineHeight(.title2) + 2 * UISpacing.spacious).rounded(.up)

	/// A title over a line of detail, with a margin above and below.
	static let rowHeight = (lineHeight(.headline) + UISpacing.tight / 2 + lineHeight(.caption1) + 2 * UISpacing.wide)
		.rounded(.up)

	/// The "No Results" title and the same margins as the field.
	static let emptyStateHeight = (lineHeight(.title3) + 2 * UISpacing.spacious + UISpacing.wide).rounded(.up)

	private static func lineHeight(_ style: NSFont.TextStyle) -> CGFloat {
		TextLineMetrics.lineHeight(for: .preferredFont(forTextStyle: style))
	}
}

@MainActor
struct CommandPaletteView: View {
	@Bindable var model: CommandPaletteModel
	let select: (CommandPaletteEntry) -> Void
	let close: () -> Void

	@FocusState private var searchIsFocused: Bool
	@Environment(\.controlActiveState) private var controlActiveState
	/// Scrolling the result list under the keyboard is motion the system can be
	/// asked to stop making.
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsEnabled

	private var contentHeight: CGFloat {
		guard model.searchText.isEmpty == false else {
			return CommandPaletteLayout.searchFieldHeight
		}
		guard model.displayedResults.isEmpty == false else {
			return CommandPaletteLayout.searchFieldHeight + CommandPaletteLayout.emptyStateHeight
		}

		let visibleRows = min(model.displayedResults.count, CommandPaletteLayout.maximumVisibleRows)
		return CommandPaletteLayout.searchFieldHeight
			+ CGFloat(visibleRows) * CommandPaletteLayout.rowHeight
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: UISpacing.wide) {
				Image(systemName: "magnifyingglass")
					.imageScale(.small)
					.foregroundStyle(.secondary)
					.accessibilityHidden(true)
				TextField(.CommandPalette.searchPlaceholder, text: $model.searchText)
					.textFieldStyle(.plain)
					.accessibilityIdentifier(AccessibilityIdentifier.commandPaletteField)
					.focused($searchIsFocused)
					.onSubmit {
						if let result = model.selectedResult {
							select(result)
						}
					}
			}
			.font(.title2)
			.padding(.horizontal, UISpacing.loose)
			.frame(height: CommandPaletteLayout.searchFieldHeight)

			if model.searchText.isEmpty == false {
				Divider()
				if model.displayedResults.isEmpty {
					ContentUnavailableView(
						String(localized: .CommandPalette.noResults),
						systemImage: "magnifyingglass"
					)
					.frame(height: CommandPaletteLayout.emptyStateHeight)
				} else {
					resultList
				}
			}
		}
		/* Glass on the floating control layer: a capsule round the field
		 alone, and a rectangle concentric with the panel once results open. */
		.glassEffect(.regular, in: model.searchText.isEmpty
			? AnyShape(.capsule)
			: AnyShape(.rect(corners: .concentric(minimum: .fixed(CommandPaletteLayout.minimumCornerRadius)), isUniform: true)))
		.frame(width: CommandPaletteLayout.width, height: contentHeight)
		.defaultFocus($searchIsFocused, true)
		.onChange(of: controlActiveState, initial: true) { _, state in
			if state == .key {
				searchIsFocused = true
			}
		}
		.onKeyPress(.downArrow) {
			moveSelection(by: 1)
			return .handled
		}
		.onKeyPress(.upArrow) {
			moveSelection(by: -1)
			return .handled
		}
		.onKeyPress(.escape) {
			if model.searchText.isEmpty {
				close()
			} else {
				model.searchText = ""
			}
			return .handled
		}
	}

	/// The keyboard stays in the search field, so VoiceOver is told which row the
	/// arrow keys reached.
	private func moveSelection(by offset: Int) {
		let previous = model.selectedResultID
		model.selectRelativeResult(offset: offset)
		guard voiceOverIsEnabled, model.selectedResultID != previous, let entry = model.selectedResult else { return }
		var announcement = AttributedString(entry.spokenDescription)
		announcement.accessibilitySpeechAnnouncementPriority = .low
		AccessibilityNotification.Announcement(announcement).post()
	}

	/** The matches, as a list rather than a stack of tapped rectangles.

	 A list is what VoiceOver counts its rows out of, and what the pointer gets
	 the row-sized hit target from. Typing stays in the search field, so the
	 list never takes the keyboard: the arrow keys above move the selection and
	 a single click opens the match under the pointer, the way a search panel
	 answers rather than the way a table is edited. */
	private var resultList: some View {
		ScrollViewReader { proxy in
			List(model.displayedResults, selection: $model.selectedResultID) { entry in
				Button {
					select(entry)
				} label: {
					CommandPaletteRow(entry: entry, isSelected: model.selectedResultID == entry.id)
						.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.disabled(entry.isEnabled == false)
				.accessibilityLabel(entry.spokenDescription)
				.accessibilityIdentifier(AccessibilityIdentifier.commandPaletteRow(entry.id))
				.listRowInsets(EdgeInsets())
				.listRowSeparator(.hidden)
			}
			.listStyle(.plain)
			.scrollContentBackground(.hidden)
			.onChange(of: model.selectedResultID) { _, identifier in
				guard let identifier else { return }
				guard reduceMotion == false else {
					proxy.scrollTo(identifier, anchor: .center)
					return
				}
				withAnimation { proxy.scrollTo(identifier, anchor: .center) }
			}
		}
		.accessibilityLabel(.CommandPalette.resultsAccessibilityLabel)
		.accessibilityIdentifier(AccessibilityIdentifier.commandPaletteResults)
	}
}

@MainActor
private struct CommandPaletteRow: View {
	let entry: CommandPaletteEntry
	let isSelected: Bool

	/// `.increased` is what a list row's ground reports while it is selected,
	/// which is the only way a row knows to stop drawing its own emphasis.
	@Environment(\.backgroundProminence) private var backgroundProminence

	/// A Settings page found by its own title says what kind of row it is.
	private var detail: String? {
		entry.detail ?? (entry.kind == .settings ? entry.kind.name : nil)
	}

	var body: some View {
		HStack(spacing: UISpacing.wide) {
			Image(systemName: entry.symbolName)
				.foregroundStyle(.secondary)
				.frame(width: UIListMetrics.glyphWidth)
			VStack(alignment: .leading, spacing: UISpacing.tight / 2) {
				Text(verbatim: entry.title)
					.font(.headline)
					.lineLimit(1)
				if let detail {
					Text(verbatim: detail)
						.font(.caption)
						.foregroundStyle(backgroundProminence == .increased ? .primary : .secondary)
						.lineLimit(1)
				}
			}
			Spacer()
			trailing
				.foregroundStyle(.secondary)
		}
		.padding(.horizontal, UISpacing.loose)
		.frame(height: CommandPaletteLayout.rowHeight)
		.opacity(entry.isEnabled ? 1 : 0.5)
	}

	/// The menu command's tick and keys, the Return key on the row it would
	/// choose, or why the row cannot be chosen.
	@ViewBuilder private var trailing: some View {
		if entry.isEnabled {
			if entry.isOn {
				Image(systemName: "checkmark")
			}
			Text(verbatim: entry.shortcut ?? (isSelected ? "↩︎" : ""))
				.font(.callout.monospacedDigit())
		} else {
			Text(.CommandPalette.notAvailable)
				.font(.caption)
		}
	}
}
