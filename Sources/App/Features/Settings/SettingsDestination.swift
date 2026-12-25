// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One sidebar row: what it is called, the symbol beside it, and the panes its
 form draws, in order.

 The sidebar is one level deep and a pane is drawn by exactly one row, so a row
 is named by the first pane it shows rather than by a second enum that has to be
 kept in step with ``SettingsPane``. */
struct SettingsDestination: Identifiable, Equatable, Sendable {
	let symbolName: String
	let title: String
	let panes: [SettingsPane]
	/** How the row is written to the key store, which has to outlive the window.

	 A row that shows a single pane is written under that pane's own name; a row
	 that gathers several panes names itself, beside the panes it draws. */
	let storedIdentifier: String

	var id: SettingsPane {
		panes[0]
	}

	/** What a search finds the row by: its title, then the names of its panes and
	 the labels of what they draw.

	 These are the localized labels the controls and the import preview use. A
	 search never depends on internal defaults keys or English-only keywords. */
	var searchLabels: [String] {
		[title] + supplementarySearchLabels.map { String(localized: $0) } + panes.flatMap { pane in
			[String(localized: pane.title)] + SettingsKeys.keys(shownIn: pane).map { String(localized: $0.title) }
		}
	}

	func matches(searchText: String) -> Bool {
		let terms = searchText.split(whereSeparator: \.isWhitespace)
		guard terms.isEmpty == false else { return true }
		let labels = searchLabels
		return terms.allSatisfy { term in
			labels.contains { $0.localizedStandardContains(String(term)) }
		}
	}

	/// Controls such as theme fields and folder actions do not each own a
	/// defaults key. Search indexes their visible labels as well as stored keys.
	private var supplementarySearchLabels: [LocalizedStringResource] {
		switch id {
		case .style:
			StylePane.searchLabels
		case .general:
			[.SettingsTransfer.settingsAndRecovery, .SettingsTransfer.importConfiguration,
			 .SettingsTransfer.exportConfiguration, .SettingsTransfer.previewBackup, .SettingsTransfer.showBackups]
		case .fileTransfers:
			[.Settings.fileTransfersDestinationLabel, .Settings.downloadDestination,
			 .Settings.fileTransfersUseDownloads, .Settings.fileTransfersPortRangeLabel]
		case .logLocation:
			[.Settings.logLocationFolderLabel, .Settings.transcriptFolder]
		default:
			[]
		}
	}

	init(
		symbol symbolName: String,
		title: LocalizedStringResource,
		panes: [SettingsPane],
		storedAs storedIdentifier: String? = nil
	) {
		precondition(panes.isEmpty == false, "A row has to show something")
		self.symbolName = symbolName
		self.title = String(localized: title)
		self.panes = panes
		if let storedIdentifier {
			self.storedIdentifier = storedIdentifier
		} else {
			precondition(panes.count == 1, "A row that gathers several panes has to name itself")
			self.storedIdentifier = panes[0].rawValue
		}
	}

	/// The row a stored identifier names, or `nil` when nothing answers to it.
	static func named(_ storedIdentifier: String) -> SettingsDestination? {
		builtIn.first { $0.storedIdentifier == storedIdentifier }
	}

	/// The row that draws `pane`, which every catalogued pane has exactly one of.
	static func row(showing pane: SettingsPane) -> SettingsDestination? {
		builtIn.first { $0.panes.contains(pane) }
	}
}

extension SettingsDestination {
	/** The Settings sidebar, in the order it lists its rows.

	 This is the one description of the window's structure: the titles, the
	 symbols, which settings each row shows, and which row a remembered
	 identifier names are all read from here. */
	static var builtIn: [SettingsDestination] {
		[
			.init(symbol: "gearshape", title: .Settings.titleOfTheGeneral, panes: [.general]),
			.init(symbol: "keyboard", title: .Settings.titleOfTheControls, panes: [.controls]),
			.init(symbol: "macwindow", title: .Settings.titleOfTheInterface, panes: [.interface]),
			.init(symbol: "paintbrush", title: .Settings.titleOfTheStyle, panes: [.style]),
			.init(symbol: "bell", title: .Settings.titleOfTheNotifications, panes: [.notifications]),
			.init(
				symbol: "text.magnifyingglass",
				title: .Settings.titleOfTheHighlights,
				panes: [.highlights]
			),
			.init(
				symbol: "line.3.horizontal.decrease.circle",
				title: .Settings.rules,
				panes: [.rules]
			),
			.init(
				symbol: "person.crop.circle",
				title: .Settings.titleOfTheIdentity,
				panes: [.defaultIdentity, .defaultIRCopMessages],
				storedAs: "identity"
			),
			.init(
				symbol: "terminal",
				title: .Settings.titleOfTheCommands,
				panes: [.commandScope, .channelManagement],
				storedAs: "commands"
			),
			.init(
				symbol: "antenna.radiowaves.left.and.right",
				title: .Settings.titleOfTheConnection,
				panes: [.floodControl, .incomingData],
				storedAs: "connection"
			),
			.init(symbol: "network", title: .Settings.titleOfTheIrcv3, panes: [.ircv3]),
			.init(symbol: "arrow.up.arrow.down", title: .Settings.fileTransfers, panes: [.fileTransfers]),
			.init(
				symbol: "gearshape.2",
				title: .Settings.titleOfTheAdvanced,
				panes: [.logLocation, .advanced],
				storedAs: "advanced"
			),
		]
	}
}
