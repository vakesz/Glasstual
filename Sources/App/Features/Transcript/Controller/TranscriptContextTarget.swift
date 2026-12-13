// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

enum TranscriptContextMenuSuppressionKey: String {
	/** A key of its own rather than the one the question used to carry: the
	 recorded answer is a button, and the buttons this alert offers changed
	 sides, so a reader who once ticked "Do not ask again" for Open would have
	 been answering Cancel from then on. */
	case openExternalURL = "Open Link In External Application"

	/** The key one scheme's "Do not ask again" is recorded under.

	 Consent to hand a `ftp:` link to another application says nothing about
	 `irc:` or `webcal:`, so each scheme is asked about, and remembered,
	 separately. The scheme is lowercased so that `FTP:` and `ftp:` are the
	 same answer. */
	static func openExternalURL(scheme: String?) -> String {
		"\(openExternalURL.rawValue) (\(scheme?.lowercased() ?? ""))"
	}
}

/// The message a "Show Original Message" item looks for, and the transcript
/// that looks.
final class TranscriptOriginalMessageRequest: NSObject {
	let identifier: String
	weak var controller: TranscriptController?

	init(identifier: String, controller: TranscriptController) {
		self.identifier = identifier
		self.controller = controller
	}
}

final class TranscriptContextTarget: NSObject {
	var foldLineNumber: String?
	var anchorURL: String?
	var channelName: String?
	var nickname: String?
	var lineNumber: String?
	var lineMessageIdentifier: String?
	var lineType: String?
	var lineNickname: String?
	var lineExcerpt: String?
	/// The XDCC pack the line under the pointer offers.
	var xdccPack: XDCCPackReference?
	/// The address an inline image under the pointer was fetched from.
	var inlineImageURL: String?
	/// The decoded image itself, so the menu can copy or save what is on screen
	/// rather than fetching it a second time.
	var inlineImage: NSImage?
}
