// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Routes what the protocol layer reports about a connection to the sheets and
 windows that are about it.

 They belong to several features and to the main window, and none of those knows
 the others, so the application shell, which owns them all, is where they are
 addressed together. */
@MainActor
final class SessionWindowPresenter: SessionWindowPresenting {
	private let mainWindowSheets: @MainActor () -> MainWindowSheetModel?
	private let maskList: ChannelMaskListWindow
	private let highlightLogs: HighlightLogWindowSessions
	private let addressBooks: AddressBookWindowSessions
	private let serverProperties: ServerPropertiesWindows
	private let applicationIsTerminating: @MainActor () -> Bool

	init(
		mainWindowSheets: @escaping @MainActor () -> MainWindowSheetModel?,
		maskList: ChannelMaskListWindow,
		highlightLogs: HighlightLogWindowSessions,
		addressBooks: AddressBookWindowSessions,
		serverProperties: ServerPropertiesWindows,
		applicationIsTerminating: @escaping @MainActor () -> Bool
	) {
		self.mainWindowSheets = mainWindowSheets
		self.maskList = maskList
		self.highlightLogs = highlightLogs
		self.addressBooks = addressBooks
		self.serverProperties = serverProperties
		self.applicationIsTerminating = applicationIsTerminating
	}

	func closeSheets(for session: ServerSession) {
		let sessionIdentifier = session.uniqueIdentifier
		mainWindowSheets()?.closeSheets { ($0 as? SessionScoped)?.sessionId == sessionIdentifier }
		maskList.close { $0.sessionId == sessionIdentifier }
		highlightLogs.close(for: sessionIdentifier)
		addressBooks.close(for: sessionIdentifier)
		/* Quitting leaves the Server Properties windows open, so they are
		 restored with the connections on the next launch. */
		if applicationIsTerminating() == false {
			serverProperties.close(forSession: sessionIdentifier)
		}
	}

	func closeSheets(forConversationId conversationId: String) {
		mainWindowSheets()?.closeSheets { ($0 as? ChannelScoped)?.channelId == conversationId }
		maskList.close { $0.channelId == conversationId }
	}

	// MARK: - Channel mask lists

	func maskListEntryReceived(
		for session: ServerSession,
		inChannelNamed channelName: String,
		modeSymbol: String,
		mask: String,
		setBy author: String?,
		creationDate date: Date?
	) -> Bool {
		guard let list = openMaskList(for: session, channelNamed: channelName, modeSymbol: modeSymbol) else {
			return false
		}

		list.receiveEntry(mask: mask, setBy: author, creationDate: date)

		return true
	}

	func maskListFinished(for session: ServerSession, inChannelNamed channelName: String, modeSymbol: String) -> Bool {
		guard let list = openMaskList(for: session, channelNamed: channelName, modeSymbol: modeSymbol) else {
			return false
		}

		list.finishReceiving()

		return true
	}

	func maskListChangeRefused(
		for session: ServerSession,
		inChannelNamed channelName: String,
		numeric: UInt,
		text: String
	) -> Bool {
		maskList.receiveRefusal(session: session, channelName: channelName, numeric: numeric, text: text)
	}

	/// The open mask list this reply belongs to, or `nil` when the reply is
	/// from another connection, for another channel, or for another of its lists.
	private func openMaskList(
		for session: ServerSession,
		channelNamed channelName: String,
		modeSymbol: String
	) -> ChannelMaskListSession? {
		guard let list = maskList.current,
		      list.matches(session: session, channelName: channelName, modeSymbol: modeSymbol)
		else {
			return nil
		}

		return list
	}

	// MARK: - Highlights

	func highlightWasLogged(_ entry: HighlightRecord) {
		/* Only a window that is already open: nothing else is showing the log,
		 and building one for every highlight logged would keep a window's worth
		 of state per connection alive for the life of the process. */
		highlightLogs.visible(for: entry.sessionId)?.addEntry(entry)
	}
}
