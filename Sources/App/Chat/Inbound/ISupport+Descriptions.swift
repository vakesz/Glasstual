// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ISupport {
	/// The network's name as the sidebar and the window title show it.
	var networkNameFormatted: String? {
		table.networkName.map { String(localized: .IRC.ircNetwork($0)) }
	}

	/// How an extended ban reads on a list, or `nil` when `mask` is not one.
	func descriptionForExtendedBanMask(_ mask: String) -> String? {
		guard advertisesExtendedBans else {
			return nil
		}

		var body = mask

		if let prefix = table.extendedBanPrefix {
			if mask.hasPrefix(prefix) == false {
				return nil
			}

			body = String(mask.dropFirst(prefix.count))
		}

		var negated = false

		if table.extendedBanPrefix != "~", body.hasPrefix("~"), body.count > 1 {
			negated = true
			body = String(body.dropFirst())
		}

		if body.isEmpty {
			return nil
		}

		let description: String

		if let account = accountName(inExtendedBanBody: body) {
			description = ExtendedBanKind.describing(type: ExtendedBanKind.account.rawValue, argument: account)
		} else {
			let type = String(body.prefix(1))

			if table.extendedBanTypes.contains(type) == false {
				return nil
			}

			var argument: String?

			if body.count > 2, body[body.index(body.startIndex, offsetBy: 1)] == ":" {
				argument = String(body.dropFirst(2))
			} else if body.count > 1 || table.extendedBanPrefix == nil {
				return nil
			}

			description = ExtendedBanKind.describing(type: type, argument: argument)
		}

		if negated {
			return String(localized: .IRC.everyoneExcept(description))
		}

		return description
	}
}
