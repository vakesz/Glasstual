// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	/// Applies the rules to `message` as a whole, with its parameters as the
	/// text and no conversation.
	@discardableResult
	func applyMessageRules(to message: Message) -> Bool {
		applyMessageRules(to: message, text: message.sequence, destination: nil)
	}

	/** Lets the user's message rules act on `message` and returns whether to print it.

	 Called once for each message, whatever it is printed as: every call may run
	 a rule's action. A message shown in several channels passes the set of
	 ``applyMessageRules(to:as:text:destination:membership:authorIsMyself:actedRules:)``
	 instead.

	 `membership` and `authorIsMyself` describe the author when the message
	 arrived. A handler that changes the member list or the local nickname first
	 reads them before it does. */
	@discardableResult
	func applyMessageRules(
		to message: Message,
		as kind: MessageRuleSubject.Kind? = nil,
		text: String?,
		destination: Conversation?,
		membership: MessageRuleSubject.Membership? = nil,
		authorIsMyself: Bool? = nil
	) -> Bool {
		var actedRules: Set<String> = []
		return applyMessageRules(
			to: message,
			as: kind,
			text: text,
			destination: destination,
			membership: membership,
			authorIsMyself: authorIsMyself,
			actedRules: &actedRules
		)
	}

	/// The same for one message that is shown in several channels. Hiding is
	/// decided for each of them, while a rule in `actedRules` has already acted
	/// on this message and does not act again.
	func applyMessageRules(
		to message: Message,
		as kind: MessageRuleSubject.Kind? = nil,
		text: String?,
		destination: Conversation?,
		membership: MessageRuleSubject.Membership? = nil,
		authorIsMyself: Bool? = nil,
		actedRules: inout Set<String>
	) -> Bool {
		guard let outcome = messageRuleOutcome(
			for: message, as: kind, text: text, destination: destination,
			membership: membership, authorIsMyself: authorIsMyself
		) else { return true }
		if let ruleID = outcome.ruleID, actedRules.insert(ruleID).inserted {
			perform(outcome, of: ruleID, receivedAt: message.receivedAt)
		}
		return !outcome.hidesMessage
	}

	/// Whether the user's message rules hide `message`. No rule acts: this is
	/// for one that history repeats.
	func messageRulesHide(_ message: Message, text: String?, destination: Conversation?) -> Bool {
		messageRuleOutcome(for: message, text: text, destination: destination)?.hidesMessage == true
	}

	private func messageRuleOutcome(
		for message: Message,
		as kind: MessageRuleSubject.Kind? = nil,
		text: String?,
		destination: Conversation?,
		membership: MessageRuleSubject.Membership? = nil,
		authorIsMyself: Bool? = nil
	) -> MessageRuleOutcome? {
		environment.services.messageRules?.evaluate(
			MessageRuleSubject(
				kind: kind ?? .command(message.command),
				text: text.map(textForRules),
				author: message.sender,
				authorIsMyself: authorIsMyself ?? nicknameIsMyself(message.sender.nickname),
				authorMembership: membership ?? ruleMembership(of: message.sender.nickname, in: destination),
				destination: destination,
				parameters: message.params
			),
			onSession: self
		)
	}

	/// What `nickname` is to `conversation` right now, as the rules read it.
	func ruleMembership(of nickname: String, in conversation: Conversation?) -> MessageRuleSubject.Membership? {
		conversation?.findMember(nickname).map(MessageRuleSubject.Membership.init)
	}

	/// `text` as an action quotes it and a forward copies it: without its
	/// formatting where the user has formatting removed.
	private func textForRules(_ text: String) -> String {
		environment.settings.removeAllFormatting ? (text as NSString).stripIRCEffects : text
	}

	/// Runs the action of the rule that matched and copies the message on.
	private func perform(_ outcome: MessageRuleOutcome, of ruleID: String, receivedAt: Date) {
		let acts = outcome.commands.isEmpty == false || outcome.log != nil
		if acts, environment.services.messageRules?.claimAction(ruleID: ruleID) == true {
			for command in outcome.commands {
				sendCommand(command)
			}
			if let log = outcome.log, let console = findConversationOrCreate(log.console, isConsole: true) {
				print(log.text, by: nil, in: console, as: .privateMessage, command: "PRIVMSG")
				setUnreadState(for: console)
			}
		}
		if let forward = outcome.forward {
			perform(forward, receivedAt: receivedAt)
		}
	}

	private func perform(_ forward: MessageRuleOutcome.Forward, receivedAt: Date) {
		guard let destination = findConversationOrCreate(forward.destination, isDirect: true) else { return }
		let isConversation = forward.kind != .notice && forward.kind != .debug
		print(
			forward.text,
			by: forward.author,
			in: destination,
			as: forward.kind,
			command: forward.command,
			receivedAt: receivedAt,
			isEncrypted: false
		) { [weak self] context in
			guard let self else { return }
			let isHighlight = isConversation && context.isHighlight
			if isHighlight {
				setHighlightState(for: destination)
			}
			setUnreadState(for: destination, isHighlight: isHighlight)
		}
	}
}
