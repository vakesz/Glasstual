// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The kinds of extended ban an `EXTBAN`-advertising server accepts.

 Each letter bans by something other than a hostmask, and the letters are the
 ones the convention settled on rather than anything ISUPPORT enumerates. */
public enum ExtendedBanKind: String {
	case account = "a"
	case channel = "c"
	case bannedFromChannel = "j"
	case muted = "m"
	case nicknameChangeBlocked = "n"
	case operatorMask = "o"
	case operatorClass = "O"
	case quieted = "q"
	case realName = "r"
	case registeredUser = "R"
	case server = "s"
	case securityGroup = "S"
	case expiration = "t"
	case text = "T"
	case unregisteredUser = "U"
	case hostmaskAndRealName = "x"
	case certificateFingerprint = "z"
}
