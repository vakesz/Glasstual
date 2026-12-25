// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

struct MentionsView: View {
	@Bindable var model: MentionsModel

	@State private var clearConfirmationIsPresented = false

	var body: some View {
		table
			.safeAreaInset(edge: .bottom, spacing: 0) {
				if model.savingFailed {
					savingFailedNotice
				}
			}
			.searchable(text: $model.searchText, placement: .toolbar, prompt: Text(.Mentions.searchPlaceholder))
			.navigationSubtitle(model.rows.isEmpty ? "" : String(localized: .Mentions.mentionCount(model.rows.count)))
			.toolbar {
				ToolbarItem(placement: .primaryAction) { serverFilter }
				ToolbarItem(placement: .primaryAction) { clearButton }
			}
			.confirmationDialog(clearTitle, isPresented: $clearConfirmationIsPresented) {
				Button(.Mentions.clear, role: .destructive) { model.clear() }
					.accessibilityIdentifier(AccessibilityIdentifier.mentionsClearConfirm)
				Button(PromptStrings.Action.cancel, role: .cancel) {}
			} message: {
				Text(.Mentions.clearMessage)
			}
			.alert(revealFailureTitle, isPresented: revealFailurePresented) {}
			.onChange(of: model.revision, initial: true) { model.refresh() }
			.frame(
				minWidth: 620,
				idealWidth: 820,
				maxWidth: .infinity,
				minHeight: 380,
				idealHeight: 480,
				maxHeight: .infinity
			)
	}

	private var table: some View {
		Table(model.rows, selection: $model.selection, sortOrder: $model.sortOrder) {
			TableColumn(
				String(localized: .Mentions.sender),
				value: \.record.nickname,
				comparator: .localizedStandard
			) { row in
				Text(verbatim: row.record.nickname).lineLimit(1)
			}
			.width(min: 80, ideal: 110)

			TableColumn(
				String(localized: .Mentions.conversation),
				value: \.record.conversationName,
				comparator: .localizedStandard
			) { row in
				conversation(of: row)
			}
			.width(min: 100, ideal: 170)

			TableColumn(String(localized: .Mentions.message)) { row in
				Text(verbatim: row.record.text).lineLimit(1).help(Text(verbatim: row.record.text))
			}
			.width(min: 200, ideal: 380)

			TableColumn(String(localized: .Mentions.time), value: \.record.date) { row in
				TimelineView(.everyMinute) { context in
					Text(verbatim: row.timeLabel(relativeTo: context.date)).lineLimit(1)
				}
				.help(Text(row.record.date, format: .dateTime))
			}
			.width(min: 100, ideal: 130)
		}
		.alternatingRowBackgrounds(model.rows.isEmpty ? .disabled : .enabled)
		.accessibilityLabel(.Mentions.windowTitle)
		.accessibilityIdentifier(AccessibilityIdentifier.mentionsTable)
		.overlay { emptyState }
		.copyable(model.selectedCopyItems)
		.contextMenu(forSelectionType: MentionRow.ID.self) { selection in
			// Hidden rather than dimmed when it cannot apply, as context menus do.
			if selection.count == 1 {
				Button(.Mentions.goToMessage) { open(selection) }
			}
		} primaryAction: { selection in
			open(selection)
		}
	}

	/// The conversation, and its server while the list shows more than one.
	private func conversation(of row: MentionRow) -> some View {
		HStack(spacing: UISpacing.regular) {
			if row.conversationExists {
				Text(verbatim: row.record.conversationName)
			} else {
				Text(.Mentions.removedConversation(row.record.conversationName))
					.foregroundStyle(.secondary)
			}
			if model.filter == .all {
				Text(verbatim: row.record.networkName)
					.foregroundStyle(.secondary)
			}
		}
		.lineLimit(1)
	}

	@ViewBuilder
	private var emptyState: some View {
		if model.rows.isEmpty {
			if model.canClear {
				ContentUnavailableView.search(text: model.searchText)
			} else {
				ContentUnavailableView(
					String(localized: .Mentions.emptyTitle),
					systemImage: "at",
					description: Text(.Mentions.emptyDescription)
				)
			}
		}
	}

	private var serverFilter: some View {
		Picker(selection: $model.filter) {
			Text(.Mentions.allServers).tag(MentionServerFilter.all)
			Divider()
			ForEach(model.servers) { server in
				Text(verbatim: server.name).tag(MentionServerFilter.server(server.id))
			}
		} label: {
			Text(.Mentions.serverFilter)
		}
		.pickerStyle(.menu)
		.help(Text(.Mentions.serverFilter))
		.accessibilityIdentifier(AccessibilityIdentifier.mentionsServerFilter)
	}

	private var clearButton: some View {
		Button(role: .destructive) {
			clearConfirmationIsPresented = true
		} label: {
			Label(.Mentions.clearMentions, systemImage: "trash")
		}
		.help(Text(.Mentions.clearMentions))
		.disabled(model.canClear == false)
		.accessibilityIdentifier(AccessibilityIdentifier.mentionsClear)
	}

	private var clearTitle: Text {
		if let server = model.filteredServerName {
			Text(.Mentions.clearServerTitle(server))
		} else {
			Text(.Mentions.clearAllTitle)
		}
	}

	private var savingFailedNotice: some View {
		Label(.Mentions.savingFailed, systemImage: "exclamationmark.triangle")
			.font(.callout)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(UISpacing.regular)
			.background(.bar)
	}

	private var revealFailureTitle: Text {
		model.revealFailure == .conversationMissing
			? Text(.Mentions.conversationMissing)
			: Text(.Mentions.messageNotFound)
	}

	private var revealFailurePresented: Binding<Bool> {
		Binding(
			get: { model.revealFailure != nil },
			set: {
				if $0 == false {
					model.revealFailure = nil
				}
			}
		)
	}

	private func open(_ selection: Set<MentionRow.ID>) {
		guard let id = selection.first, selection.count == 1 else { return }
		Task { await model.open(rowWithID: id) }
	}
}
