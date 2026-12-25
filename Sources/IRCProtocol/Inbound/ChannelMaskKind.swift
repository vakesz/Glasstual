// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Which list of masks a channel keeps a mask on.

 Bans, ban exceptions, invite exceptions and quiets are four lists with the
 same shape: a mask, who set it and when. They share the numerics that read
 them back and the window that shows them, so one kind names all four. */
public enum ChannelMaskKind: Sendable {
	case ban
	case inviteException
	case banException
	case quiet

	/// The list numeric and the one that ends it name the same list, so both
	/// map to it: the mode letter a reply belongs to has to be answerable for
	/// the end of a list as well as for its entries. Any other numeric names no
	/// list.
	public init?(numeric: ServerNumeric) {
		switch numeric {
		case .banlist, .endofbanlist: self = .ban
		case .invitelist, .endofinvitelist: self = .inviteException
		case .exceptlist, .endofexceptlist: self = .banException
		case .quietlist, .endofquietlist: self = .quiet
		default: return nil
		}
	}

	/// The ISUPPORT list this kind is, which is what names its mode letter:
	/// `EXCEPTS` and `INVEX` may advertise a letter other than `e` and `I`.
	public var supportListKind: ISupportListKind {
		switch self {
		case .ban: .ban
		case .banException: .banException
		case .inviteException: .inviteException
		case .quiet: .quiet
		}
	}
}
