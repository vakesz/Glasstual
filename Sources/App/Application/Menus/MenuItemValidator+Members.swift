// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol

// MARK: - Commands judged by the members they were opened on

extension MenuItemValidator {
	/// Whether the members `item` was opened on allow `command`. Any command
	/// that does not read them is allowed.
	func isAllowedForMembers(_ command: MenuCommand, on item: NSMenuItem) -> Bool {
		switch command {
		case .muteUser:
			memberIsMuted(for: item) == false
		case .unmuteUser:
			memberIsMuted(for: item) == true
		case .addIgnore:
			memberIsIgnored(for: item) == false
		case .modifyIgnore, .removeIgnore:
			memberIsIgnored(for: item) == true
		case .messagePrivatelyInChannel, .changeColor:
			context.selectedMembers(for: item).count == 1
		case .banAccount:
			canBanAccount(for: item)
		case .giveOp, .giveHalfop, .giveVoice, .takeOp, .takeHalfop, .takeVoice:
			canChangeRank(command, for: item)
		default:
			true
		}
	}

	/// Whether the clicked person is muted, or `nil` where there is no one
	/// person to mute.
	func memberIsMuted(for item: NSMenuItem) -> Bool? {
		context.muteTarget(for: item).map { $0.session.isUserMuted(nickname: $0.nickname) }
	}

	/// Whether the clicked member already has an ignore entry. `nil` where the
	/// question does not apply — no single member, or no hostmask — which
	/// disables all three ignore commands.
	private func memberIsIgnored(for item: NSMenuItem) -> Bool? {
		let members = context.selectedMembers(for: item)
		guard members.count == 1, let session, let hostmask = members.first?.user.hostmask else { return nil }
		return session.findIgnores(forHostmask: hostmask).isEmpty == false
	}

	/// An account ban applies when the server announced account bans and every
	/// selected member is logged in to an account to name in one.
	private func canBanAccount(for item: NSMenuItem) -> Bool {
		guard session?.supportInfo.accountExtendedBanNames.isEmpty == false else { return false }
		let members = context.selectedMembers(for: item)
		return members.isEmpty == false && members.allSatisfy { $0.user.account != nil }
	}

	/// A rank command applies when the member does not already stand where it
	/// would put them, and the server knows the rank at all.
	private func canChangeRank(_ command: MenuCommand, for item: NSMenuItem) -> Bool {
		let members = context.selectedMembers(for: item)
		let supportsHalfOp = session?.supportInfo.modeSymbolIsUserPrefix("h") == true

		guard members.count == 1, let user = members.first else {
			/* A multiple selection has no single rank to compare against, so
			 every rank command applies to it. */
			return members.isEmpty == false
				&& (supportsHalfOp || (command != .giveHalfop && command != .takeHalfop))
		}

		let hasOp = user.ranks.contains(.normalOperator)
		let hasVoice = user.ranks.contains(.voiced)
		let hasHalfOp = supportsHalfOp && user.ranks.contains(.halfOperator)

		return switch command {
		case .giveOp: hasOp == false
		case .takeOp: hasOp
		case .giveVoice: hasVoice == false
		case .takeVoice: hasVoice
		case .giveHalfop: supportsHalfOp && hasHalfOp == false
		case .takeHalfop: supportsHalfOp && hasHalfOp
		default: false
		}
	}
}
