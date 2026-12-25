// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

// MARK: - Ranks, removal from a channel and IRC operator commands

extension MenuActionController {
	@objc func memberModeGiveOp(_ sender: NSMenuItem?) {
		performMode("OP", sender: sender)
	}

	@objc func memberModeTakeOp(_ sender: NSMenuItem?) {
		performMode("DEOP", sender: sender)
	}

	@objc func memberModeGiveHalfop(_ sender: NSMenuItem?) {
		performMode("HALFOP", sender: sender)
	}

	@objc func memberModeTakeHalfop(_ sender: NSMenuItem?) {
		performMode("DEHALFOP", sender: sender)
	}

	@objc func memberModeGiveVoice(_ sender: NSMenuItem?) {
		performMode("VOICE", sender: sender)
	}

	@objc func memberModeTakeVoice(_ sender: NSMenuItem?) {
		performMode("DEVOICE", sender: sender)
	}

	@objc func memberKickFromChannel(_ sender: NSMenuItem?) {
		performChannelModeration(.kick, sender: sender) { session, channel, nickname in
			session.kick(nickname, in: channel)
		}
	}

	@objc func memberBanFromChannel(_ sender: NSMenuItem?) {
		performChannelModeration(.ban, sender: sender) { session, channel, nickname in
			session.sendCommand("BAN \(nickname)", completeTarget: true, target: channel.name)
		}
	}

	@objc func memberBanAccountFromChannel(_ sender: NSMenuItem?) {
		performChannelModeration(.banAccount, sender: sender) { session, channel, nickname in
			session.sendCommand(MemberModerationCommand.banAccount(nickname), completeTarget: true, target: channel.name)
		}
	}

	@objc func memberKickbanFromChannel(_ sender: NSMenuItem?) {
		performChannelModeration(.kickban, sender: sender) { session, channel, nickname in
			session.sendCommand(
				MemberModerationCommand.kickban(nickname, reason: SettingsKeys.Commands.kickMessage.value),
				completeTarget: true,
				target: channel.name
			)
		}
	}

	@objc func memberKillFromServer(_ sender: NSMenuItem?) {
		performOperatorCommand("KILL", reason: SettingsKeys.Commands.irCopKillMessage.value, sender: sender)
	}

	@objc func memberShunOnServer(_ sender: NSMenuItem?) {
		performOperatorCommand("SHUN", reason: SettingsKeys.Commands.irCopShunMessage.value, sender: sender)
	}

	@objc func memberBanFromServer(_ sender: NSMenuItem?) {
		performGline(sender: sender)
	}

	@objc func memberSetVirtualHost(_ sender: NSMenuItem?) {
		showSetVirtualHostPrompt(sender: sender)
	}

	/// Whether the channel the question named is still one this session is in:
	/// the nicknames it listed mean nothing in a channel that was left or
	/// replaced while the sheet was up.
	static func channelAcceptsModeration(_ channel: Conversation, on session: ServerSession) -> Bool {
		session.isLoggedIn && channel.isActive && session.findConversation(channel.name) === channel
	}

	/// The question asking for the virtual host to give several members.
	static var virtualHostRequest: AlertRequest {
		AlertRequest(
			title: PromptStrings.VirtualHost.title,
			body: PromptStrings.VirtualHost.body,
			defaultButton: PromptStrings.Action.confirmation,
			alternateButton: PromptStrings.Action.cancel,
			field: .text(placeholder: PromptStrings.VirtualHost.placeholder, initialValue: ""),
			keywords: [.default: .submit, .alternate: .cancel]
		)
	}
}

private extension MenuActionController {
	func performMode(_ command: String, sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender),
		      target.session.isLoggedIn, target.conversation.isChannel
		else { return }
		context.deselectMembers(for: sender)
		target.session.sendCommand(
			MemberModerationCommand.mode(command, nicknames: target.nicknames),
			completeTarget: true,
			target: target.conversation.name
		)
	}

	/** Asks, then applies `action` to each selected member. Kick, ban and kickban
	 only mean anything inside a `#channel`, so the one guard they share sits here.

	 The target is read once, before the sheet: the selection can change while
	 it is up, and the question names the people the answer will act on. */
	func performChannelModeration(
		_ kind: ChannelModeration,
		sender: NSMenuItem?,
		action: @escaping (ServerSession, Conversation, String) -> Void
	) {
		guard let target = context.commandTarget(for: sender),
		      target.session.isLoggedIn, target.conversation.isChannel
		else { return }
		let session = target.session
		let channel = target.conversation
		let nicknames = target.nicknames
		guard nicknames.isEmpty == false else { return }

		let request = kind.request(members: nicknames.formatted(.list(type: .and)), channel: channel.name)
		services.prompts.present(
			request, about: session.promptScope(in: channel, boundToConnection: true, revealsMainWindow: false)
		) { answer in
			guard answer.response == .default, Self.channelAcceptsModeration(channel, on: session) else { return }
			for nickname in nicknames {
				action(session, channel, nickname)
			}
			self.context.deselectMembers(for: sender)
		}
	}

	func performOperatorCommand(_ command: String, reason: String, sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender), target.session.isLoggedIn else { return }
		for nickname in target.nicknames {
			target.session.sendCommand(
				MemberModerationCommand.operatorCommand(command, nickname: nickname, reason: reason)
			)
		}
		context.deselectMembers(for: sender)
	}

	func performGline(sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender), target.session.isLoggedIn else { return }
		for nickname in target.nicknames {
			if target.session.nicknameIsMyself(nickname) {
				target.session.printDebugInformation(
					String(localized: .IRC.glasstualHasPreventedYouFromBanning(target.session.serverAddress ?? "")),
					in: target.conversation
				)
				continue
			}
			target.session.sendCommand(MemberModerationCommand.operatorCommand(
				"GLINE",
				nickname: nickname,
				reason: SettingsKeys.Commands.irCopGlineMessage.value
			))
		}
		context.deselectMembers(for: sender)
	}

	func showSetVirtualHostPrompt(sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender), target.session.isLoggedIn,
		      target.nicknames.isEmpty == false
		else { return }
		context.deselectMembers(for: sender)
		let session = target.session
		let nicknames = target.nicknames
		/* One member's virtual host is a command the reader finishes; several
		 members share one answer, asked once. */
		if nicknames.count == 1, let nickname = nicknames.first, mainWindow.selectedItem != nil,
		   case let .prefill(command, selection) = EditorRouting.route(
		   	.virtualHost(nickname: nickname), style: SettingsKeys.Interaction.style.value
		   )
		{
			mainWindow.prefillInput(command, selecting: selection)
			return
		}
		services.prompts.present(Self.virtualHostRequest, about: session.promptScope(
			in: target.conversation,
			boundToConnection: false
		)) { answer in
			guard answer.response == .default, let input = answer.text else { return }
			let vhost = input.firstToken
			guard vhost.isEmpty == false else { return }
			for nickname in nicknames {
				session.sendCommand(
					MemberModerationCommand.setVhost(vhost, nickname: nickname),
					completeTarget: false,
					target: nil
				)
			}
		}
	}
}
