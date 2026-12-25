// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Synchronous acceptance only. The shared FIFO outlives individual loggers,
/// including a close followed immediately by a new logger for the same file.
@MainActor
final class FileLogger {
	private let identifier = UUID()
	private let commands: FileLogCommands
	private let fixedDestination: FileLogDestination?
	private weak var session: ServerSession?
	private weak var conversation: Conversation?

	init(conversation: Conversation, commands: FileLogCommands) {
		session = conversation.associatedSession
		self.conversation = conversation
		self.commands = commands
		fixedDestination = nil
	}

	init(session: ServerSession, commands: FileLogCommands, destination: FileLogDestination? = nil) {
		self.session = session
		self.commands = commands
		fixedDestination = destination
	}

	isolated deinit {
		commands.submit(.close(identifier))
	}

	func writeChatLine(_ chatLine: ChatLine) {
		let body = if let conversation {
			chatLine.renderedBodyForTranscriptLog(in: conversation)
		} else {
			chatLine.renderedBodyForTranscriptLog
		}
		writePlainText(body)
	}

	func writePlainText(_ string: String) {
		guard let destination else { return }
		commands.submit(.write(identifier, destination, Date(), string))
	}

	func close() {
		commands.submit(.close(identifier))
	}

	func reopenIfNeeded() {
		commands.submit(.reopen(identifier, destination, Date()))
	}

	private var destination: FileLogDestination? {
		if let fixedDestination {
			return fixedDestination
		}
		let item: ChatItem? = if let conversation {
			conversation
		} else {
			session
		}
		guard let item, let relativePath = TranscriptPath.relative(for: item) else { return nil }
		let bookmark = item.chatSettings.transcriptFolderBookmark
		guard !bookmark.isEmpty else { return nil }
		return FileLogDestination(folder: .bookmark(bookmark), relativePath: relativePath)
	}
}
