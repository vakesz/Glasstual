// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import SwiftUI

struct ScrollbackSearchView: View {
	@Bindable var model: ScrollbackSearchModel

	@State private var showsFilters = false

	var body: some View {
		results
			.frame(minWidth: 520, minHeight: 360)
			.navigationSubtitle(subtitle)
			.searchable(
				text: $model.text,
				placement: .toolbar,
				prompt: Text(.ScrollbackSearch.searchPlaceholder)
			)
			.searchScopes($model.scope) {
				ForEach(ScrollbackSearchScope.allCases.filter(model.isAvailable)) { scope in
					Text(label(for: scope)).tag(scope)
				}
			}
			.onSubmit(of: .search) { Task { await model.openSelection() } }
			.toolbar {
				ToolbarItem(placement: .primaryAction) {
					filtersButton
				}
			}
			.alert(
				String(localized: .ScrollbackSearch.lineNotStored),
				isPresented: revealFailurePresented
			) {}
			.onAppear { model.refreshTargets() }
			.onKeyPress(.downArrow) {
				model.moveSelection(by: 1)
				return .handled
			}
			.onKeyPress(.upArrow) {
				model.moveSelection(by: -1)
				return .handled
			}
	}

	/// Sender and dates narrow a search the way Mail's filter does: one
	/// toolbar button, filled while a filter applies.
	private var filtersButton: some View {
		Button(
			String(localized: .ScrollbackSearch.filters),
			systemImage: model.hasFilters
				? "line.3.horizontal.decrease.circle.fill"
				: "line.3.horizontal.decrease.circle"
		) {
			showsFilters.toggle()
		}
		.help(String(localized: .ScrollbackSearch.filters))
		.accessibilityIdentifier(AccessibilityIdentifier.scrollbackSearchFilters)
		.popover(isPresented: $showsFilters, arrowEdge: .bottom) {
			ScrollbackSearchFilters(model: model)
		}
	}

	private var subtitle: String {
		guard model.phase == .finished || model.phase == .searching, model.groups.isEmpty == false else { return "" }
		return model.isTruncated
			? String(localized: .ScrollbackSearch.resultCountTruncated(model.resultCount))
			: String(localized: .ScrollbackSearch.resultCount(model.resultCount))
	}

	private var revealFailurePresented: Binding<Bool> {
		Binding(
			get: { model.revealFailed },
			set: {
				if $0 == false {
					model.dismissRevealFailure()
				}
			}
		)
	}

	private func label(for scope: ScrollbackSearchScope) -> String {
		switch scope {
		case .all: String(localized: .ScrollbackSearch.scopeAll)
		case .server: String(localized: .ScrollbackSearch.scopeServer)
		case .conversation: String(localized: .ScrollbackSearch.scopeConversation)
		}
	}

	/** The result list, with whatever stands in for results over it.

	 The list is in the window from the start rather than put there when the
	 first results arrive. Built at that moment, with the search scopes just
	 added to the toolbar, it drew its first group header as tall as the
	 toolbar is, which left a gap two rows high above the first result
	 whenever the results did not fill the window. */
	private var results: some View {
		resultList
			.overlay { status }
	}

	/// What the window says while there are no results to list.
	@ViewBuilder
	private var status: some View {
		switch model.phase {
		case .idle:
			ContentUnavailableView(
				String(localized: .ScrollbackSearch.promptTitle),
				systemImage: "text.magnifyingglass",
				description: Text(.ScrollbackSearch.promptDescription)
			)
		case .searching where model.groups.isEmpty:
			ProgressView()
				.controlSize(.small)
		case let .failed(reason):
			ContentUnavailableView(
				String(localized: .ScrollbackSearch.failedTitle),
				systemImage: "exclamationmark.triangle",
				description: Text(verbatim: reason)
			)
		case .finished where model.groups.isEmpty:
			ContentUnavailableView.search(text: model.text)
		case .searching, .finished:
			EmptyView()
		}
	}

	private var resultList: some View {
		List(selection: $model.selection) {
			ForEach(model.groups) { group in
				Section {
					ForEach(group.rows) { row in
						ScrollbackSearchRowView(row: row, query: model.markedText)
							.tag(row.id)
							.accessibilityAction { Task { await model.open(row) } }
					}
				} header: {
					ScrollbackSearchGroupHeader(group: group)
				}
			}
		}
		.listStyle(.inset)
		.contextMenu(forSelectionType: ScrollbackSearchRow.ID.self) { _ in
		} primaryAction: { _ in
			Task { await model.openSelection() }
		}
		.accessibilityLabel(Text(.ScrollbackSearch.resultsAccessibilityLabel))
		.accessibilityIdentifier(AccessibilityIdentifier.scrollbackSearchResults)
	}
}

/// The sender and date filters, in the popover the toolbar's filter button shows.
private struct ScrollbackSearchFilters: View {
	@Bindable var model: ScrollbackSearchModel

	var body: some View {
		Form {
			TextField(
				String(localized: .ScrollbackSearch.sender),
				text: $model.sender,
				prompt: Text(.ScrollbackSearch.senderPlaceholder)
			)
			.accessibilityIdentifier(AccessibilityIdentifier.scrollbackSearchSender)
			Toggle(.ScrollbackSearch.limitDates, isOn: $model.restrictsDates)
				.accessibilityIdentifier(AccessibilityIdentifier.scrollbackSearchDates)
			if model.restrictsDates {
				DatePicker(.ScrollbackSearch.fromDate, selection: $model.fromDate, displayedComponents: .date)
				DatePicker(.ScrollbackSearch.throughDate, selection: $model.throughDate, displayedComponents: .date)
			}
		}
		.formStyle(.grouped)
		.frame(width: 320)
		.fixedSize(horizontal: false, vertical: true)
	}
}

private struct ScrollbackSearchGroupHeader: View {
	let group: ScrollbackSearchGroup

	var body: some View {
		HStack(spacing: UISpacing.regular) {
			Text(verbatim: group.conversationName)
				.font(.headline)
			if group.serverName.isEmpty == false {
				Text(verbatim: group.serverName)
					.foregroundStyle(.secondary)
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}
}

private struct ScrollbackSearchRowView: View {
	let row: ScrollbackSearchRow
	let query: String

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			HStack(spacing: UISpacing.regular) {
				Text(verbatim: row.hit.sender)
					.font(.subheadline.weight(.semibold))
				Spacer()
				Text(row.hit.date, format: .dateTime.year().month().day().hour().minute())
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			Text(ScrollbackSearchSnippet.make(text: row.hit.text, query: query))
				.lineLimit(3)
		}
		.padding(.vertical, 2)
		.accessibilityElement(children: .combine)
	}
}

/** The part of a matching line a result row shows: the text around the first
 match, with every match marked.

 Matching ignores case and accents exactly as the search itself does, so a row
 never shows a line without the words that found it. */
nonisolated enum ScrollbackSearchSnippet {
	static let maximumLength = 160
	/// How much text before the first match is kept, so the match is not at the edge.
	static let leadingContext = 40

	static func make(text: String, query: String) -> AttributedString {
		let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
		let flat = text.replacingOccurrences(of: "\n", with: " ")
		let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
		var start = flat.startIndex
		var prefix = ""
		if needle.isEmpty == false, let first = flat.range(of: needle, options: options) {
			let offset = flat.distance(from: flat.startIndex, to: first.lowerBound)
			if offset > leadingContext {
				start = flat.index(first.lowerBound, offsetBy: -leadingContext)
				prefix = "\u{2026}"
			}
		}
		var shown = String(flat[start...].prefix(maximumLength))
		let truncated = flat[start...].count > maximumLength
		if truncated {
			shown += "\u{2026}"
		}
		var result = AttributedString(prefix + shown)
		guard needle.isEmpty == false else { return result }

		let plain = String(result.characters)
		var searchStart = plain.startIndex
		while searchStart < plain.endIndex,
		      let found = plain.range(of: needle, options: options, range: searchStart ..< plain.endIndex)
		{
			if let range = Range(found, in: result) {
				result[range].inlinePresentationIntent = .stronglyEmphasized
			}
			searchStart = found.upperBound
		}
		return result
	}
}

/// One match as the result list shows it: the stored hit and the names of the
/// conversation and server it belongs to.
struct ScrollbackSearchRow: Identifiable, Equatable, Sendable {
	let hit: ScrollbackSearchHit
	let conversationName: String
	let serverName: String

	var id: String {
		hit.id
	}
}

/// The rows of one conversation, which is how the list is grouped.
struct ScrollbackSearchGroup: Identifiable, Equatable, Sendable {
	let viewIdentifier: String
	let conversationName: String
	let serverName: String
	let rows: [ScrollbackSearchRow]

	var id: String {
		viewIdentifier
	}

	/// Rows grouped by conversation, the conversation with the newest match
	/// first, each group newest first. `rows` arrive newest first already.
	static func grouping(_ rows: [ScrollbackSearchRow]) -> [Self] {
		var order: [String] = []
		var grouped: [String: [ScrollbackSearchRow]] = [:]
		for row in rows {
			if grouped[row.hit.viewIdentifier] == nil {
				order.append(row.hit.viewIdentifier)
			}
			grouped[row.hit.viewIdentifier, default: []].append(row)
		}
		return order.compactMap { identifier in
			guard let rows = grouped[identifier], let first = rows.first else { return nil }
			return Self(
				viewIdentifier: identifier, conversationName: first.conversationName,
				serverName: first.serverName, rows: rows
			)
		}
	}
}
