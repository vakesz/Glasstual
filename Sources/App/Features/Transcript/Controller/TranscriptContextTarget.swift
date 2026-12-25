// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol

enum TranscriptContextMenuSuppressionKey: String {
	/** The name the answer is recorded under. What is recorded is which button
	 was pressed, so an alert whose buttons change sides needs a new name here:
	 under the old one a recorded Open would answer Cancel. */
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

/// What a click, the caret or a context menu names: the thing itself, and the
/// line it belongs to.
struct TranscriptContextTarget {
	/// The line under the pointer. Text that carries nothing is nil, never empty.
	struct Line {
		var number: String
		var messageIdentifier: String?
		var kind: ChatLineKind?
		/// The line's author, not whichever name the click landed on: a reply
		/// raised from a message body answers the person who wrote it.
		var nickname: String?
		var excerpt: String?
		/// The XDCC pack the line offers.
		var xdccPack: XDCCPackReference?
	}

	/// The one thing the character stands for, which decides the menu.
	enum Subject {
		/// The summary of folded lines, named by the line it is drawn for.
		case fold(String)
		/// An inline image: the picture on screen, so a menu copies or saves it
		/// without fetching it again, and the address it came from.
		case image(NSImage, address: String)
		case link(String)
		case nickname(String)
		case channel(String)
		case text
	}

	var line: Line?
	var subject: Subject = .text
}
