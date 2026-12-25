// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Which way a transfer runs, and which side opens the port for it.
nonisolated enum FileTransferRole: Equatable, Sendable {
	/// `DCC SEND`: the receiver dials the port the offer names.
	case sendListening
	/// A reverse offer: the receiver opens the port, and names it when it
	/// answers with the offer's token.
	case sendReverse
	/// The sender's offer named a port to dial.
	case receiveDialing
	/// The answer to a reverse offer: this side opens the port, and the token
	/// says which offer it is for.
	case receiveListening(token: String)

	var isSender: Bool {
		switch self {
		case .sendListening, .sendReverse: true
		case .receiveDialing, .receiveListening: false
		}
	}

	/// Whether the receiver opens the port, rather than the sender.
	var isReversed: Bool {
		switch self {
		case .sendReverse, .receiveListening: true
		case .sendListening, .receiveDialing: false
		}
	}

	var direction: FileTransferDirection {
		isSender ? .outgoing : .incoming
	}
}
