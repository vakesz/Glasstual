// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

public enum ISupportListKind: UInt, Sendable {
	case ban = 0
	case banException = 1
	case inviteException = 2
	case quiet = 3
}
