// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Why a transfer stopped: its connection or its file failed, or the
/// negotiation around them did.
nonisolated enum FileTransferFailure: Equatable, Sendable {
	case transport(DCCTransferError)
	case invalidResumePosition
	case notConnectedToIRC
	/// The peer never answered a RESUME.
	case resumeNotAnswered
	case sourceIPAddressUnknown
}
