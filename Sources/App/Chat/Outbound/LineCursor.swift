// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

private let truncationPRIVMSGCommandConstant = 9
private let truncationACTIONCommandConstant = 17
private let truncationNOTICECommandConstant = 8
private let truncationHostmaskConstant = 60

/// Byte count of `string` on the wire. The 512-byte IRC line limit is a byte
/// budget, so UTF-16 code units must not be counted against it.
private func wireByteCount(_ string: String, encoding: UInt) -> Int {
	let count = (string as NSString).lengthOfBytes(using: encoding)

	return count > 0 ? count : string.utf8.count
}

extension LineBudget {
	/** The budget for one line of `lineType` addressed to `targetName`.

	 The framing charged up front is what the *server* will prepend when it
	 relays the line: `:hostmask COMMAND target :`, plus the CR LF. The
	 hostmask is only known once the server has told us, so a constant stands
	 in until it has. */
	static func forMessage(
		toTarget targetName: String,
		on session: ServerSession,
		lineType: ChatLineKind,
		encoding: UInt
	) -> LineBudget {
		var overhead = 1

		if let userHostmask = session.identity.hostmask {
			overhead += wireByteCount(userHostmask, encoding: encoding)
		} else {
			overhead += truncationHostmaskConstant
		}

		switch lineType {
		case .privateMessage, .privateMessageNoHighlight:
			overhead += truncationPRIVMSGCommandConstant
		case .action, .actionNoHighlight:
			overhead += truncationACTIONCommandConstant
		case .notice:
			overhead += truncationNOTICECommandConstant
		default:
			preconditionFailure("Line type not supported")
		}

		overhead += wireByteCount(targetName, encoding: encoding)
		overhead += 2
		overhead += 2

		let maximum = ProtocolLimits.bodyLimit(forAdvertisedLineLength: Int(session.supportInfo.maximumLineLength))

		return LineBudget(overhead: overhead, maximum: maximum)
	}
}

/** One message's text, consumed one wire line at a time.

 A message longer than the line budget goes out as several lines, and each of
 them is cut from the front of what is left. The cursor is a value that hands
 back the remainder, so no mutable AppKit object sits in the send path. */
struct LineCursor {
	private var remaining: NSAttributedString
	private let keepsBreakSpace: Bool
	private var isContinuation = false

	/// `keepsBreakSpace` leaves the space a word wrap broke at on the front of
	/// the next line, for a caller that rebuilds the text by concatenation.
	/// Every other send drops it, so a continuation line does not start indented.
	init(_ text: NSAttributedString, keepsBreakSpace: Bool = false) {
		remaining = text
		self.keepsBreakSpace = keepsBreakSpace
	}

	/// How much of the text is still to be sent. Each line consumes a prefix,
	/// so this only ever falls, and reaching zero is what ends the message.
	/// For tests: they watch it fall to prove every pass makes progress.
	var length: Int {
		remaining.length
	}

	/// For tests: the send loop ends on `nextLine` answering `nil`, so nothing in
	/// the app asks this — a test does, to say the cursor was fully consumed.
	var isEmpty: Bool {
		length == 0
	}

	/** The next wire line, or `nil` once there is nothing left to send.

	 `nil` also answers the case a caller would otherwise have to guard by hand:
	 formatting that consumed nothing loops forever, so a pass that makes no
	 progress ends the message instead. */
	mutating func nextLine(
		forTarget targetName: String,
		on session: ServerSession,
		with lineType: ChatLineKind
	) -> String? {
		if isContinuation, keepsBreakSpace == false, remaining.length > 0,
		   let first = (remaining.string as NSString).substring(to: 1).unicodeScalars.first,
		   CharacterSet.whitespaces.contains(first)
		{
			remaining = remaining.attributedSubstring(from: NSRange(location: 1, length: remaining.length - 1))
		}

		guard remaining.length > 0 else {
			return nil
		}

		var consumed = NSRange()
		let line = remaining.stringFormatted(
			forTarget: targetName,
			on: session,
			with: lineType,
			effectiveRange: &consumed
		)

		let end = consumed.location + consumed.length

		guard consumed.location == 0, end > 0, end <= remaining.length else {
			return nil
		}

		remaining = remaining.attributedSubstring(
			from: NSRange(location: end, length: remaining.length - end)
		)

		isContinuation = true

		return line
	}
}
