// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One token of an ISUPPORT line as the server sent it.
///
/// A token is either `KEY=value` or a bare `KEY` standing for a feature the
/// server merely announces. The most recent line is kept verbatim so the
/// numeric handler can spell it back out as the server sent it.
enum ISupportValue: Sendable, Equatable {
	case flag
	case text(String)
}
