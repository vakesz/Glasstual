// Copyright (c) 2015 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

/** Decides what the user's message rules make of inbound text and commands.

 The session asks as each message is handled, so everything here runs on the
 main actor beside the models it reads. Answering changes nothing the session
 owns: the session carries out what the answer asks for. */
@MainActor
final class MessageRuleMatcher {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "MessageRuleMatcher"
	)

	/** The most of a message a rule pattern is matched against, in UTF-8 bytes.

	 An IRC line is 512 bytes including its command and prefix, so no chat
	 message body is longer; anything that is has not come from a chat line. */
	static let subjectByteLimit = 512

	/// The console conversation a rule with "log this match" writes into. The
	/// name is shown in the sidebar.
	private static let actionLogConsoleName = "Filter Actions"

	/// What "ignores operators" refuses to match: half operator and up.
	private static let operatorRanks: UserRank = [
		.halfOperator, .normalOperator, .superOperator, .channelOwner,
	]

	private let rulesProvider: () -> [MessageRule]
	private var lastActionDates: [String: TimeInterval] = [:]
	/// Patterns that ran out of their match budget, which stay out of matching
	/// until the rules are edited or reloaded.
	private var exhaustedPatterns: Set<String> = []

	init(rules: @escaping () -> [MessageRule]) {
		rulesProvider = rules
	}

	private var rules: [MessageRule] {
		rulesProvider()
	}

	/// Forgets the per-rule flood-control stamps and the exhausted patterns.
	/// Called when the rules change, because both are keyed by what they held.
	func rulesDidChange() {
		exhaustedPatterns.removeAll()
		let validIdentifiers = Set(rules.lazy.filter { $0.actionFloodControlInterval > 0 }.map(\.id))
		lastActionDates = lastActionDates.filter { validIdentifiers.contains($0.key) }
	}
}

extension MessageRuleMatcher: MessageRuleFiltering {
	/// The first rule that matches decides.
	func evaluate(_ subject: MessageRuleSubject, onSession session: ServerSession) -> MessageRuleOutcome {
		var searchable: String?
		for rule in rules where accepts(subject.kind, rule: rule) {
			guard matchesDestination(rule, subject: subject, session: session),
			      matchesSender(rule, subject: subject),
			      matchesText(rule, subject: subject, searchable: &searchable)
			else { continue }

			return outcome(of: rule, for: subject, session: session)
		}
		return .none
	}

	func claimAction(ruleID: String) -> Bool {
		guard let rule = rules.first(where: { $0.id == ruleID }) else { return false }
		let interval = TimeInterval(rule.actionFloodControlInterval)
		guard interval > 0 else { return true }
		let now = Date.timeIntervalSinceReferenceDate
		if let lastAction = lastActionDates[ruleID], now - lastAction <= interval {
			return false
		}
		lastActionDates[ruleID] = now
		return true
	}
}

// MARK: - Matching

private extension MessageRuleMatcher {
	func accepts(_ kind: MessageRuleSubject.Kind, rule: MessageRule) -> Bool {
		switch kind {
		case let .command(command):
			rule.isCommandEnabled(command)
		case .line(.privateMessage), .line(.privateMessageNoHighlight):
			rule.isEventEnabled(.plainTextMessage)
		case .line(.action), .line(.actionNoHighlight):
			rule.isEventEnabled(.actionMessage)
		case .line(.notice):
			rule.isEventEnabled(.noticeMessage)
		case .line:
			true
		}
	}

	func matchesDestination(_ rule: MessageRule, subject: MessageRuleSubject, session: ServerSession) -> Bool {
		let limit = rule.destination
		let destination = subject.destination
		if limit != .unrestricted || rule.ignoresOperators, destination == nil, !subject.author.isServer {
			return false
		}

		switch limit {
		case .channels:
			return destination?.isChannel == true
		case .privateMessages:
			return destination?.isDirect == true
		case .specificItems:
			let channelMatches: Bool = if let identifier = destination?.uniqueIdentifier {
				rule.limitedChannelIDs.contains(identifier)
			} else {
				false
			}
			return rule.limitedSessionIDs.contains(session.uniqueIdentifier) || channelMatches
		case .unrestricted:
			return true
		}
	}

	func matchesSender(_ rule: MessageRule, subject: MessageRuleSubject) -> Bool {
		if rule.isLimitedToMyself {
			return subject.authorIsMyself
		}

		let author = subject.author
		if !rule.senderMatch.isEmpty {
			let identity = author.isServer ? author.nickname : author.hostmask
			guard matches(rule.senderMatch, subject: identity) else {
				return false
			}
		}

		guard subject.destination?.isChannel == true, !author.isServer else { return true }

		if rule.ageLimit > 0 {
			guard let membership = subject.authorMembership else { return false }

			/* The editor asks for the membership age the rule applies to, so a
			 sender outside that comparison is the one that does not match. */
			let age = Date().timeIntervalSince1970 - membership.creationTime
			let limit = Double(rule.ageLimit)

			switch rule.ageComparator {
			case .lessThan where age >= limit: return false
			case .greaterThan where age <= limit: return false
			default: break
			}
		}

		if rule.ignoresOperators {
			guard let membership = subject.authorMembership else { return false }
			return membership.ranks.isDisjoint(with: Self.operatorRanks)
		}
		return true
	}

	/** Whether the rule's pattern matches the text of the message.

	 `searchable` holds the text with its control codes removed, produced the
	 first time a rule with a pattern needs it, so one message is stripped once
	 however many rules read it. A command may have no text, and then a pattern
	 has nothing to refuse it on. */
	func matchesText(_ rule: MessageRule, subject: MessageRuleSubject, searchable: inout String?) -> Bool {
		guard let text = subject.text else {
			if case .command = subject.kind {
				return true
			}
			return false
		}
		guard !rule.match.isEmpty else { return true }
		let stripped = searchable ?? TextFormatting.removingControlCodes(from: text)
		searchable = stripped
		return matches(rule.match, subject: stripped)
	}

	/** Whether a user-authored pattern matches remote text, within a budget.

	 Every rule is tried against every line that arrives, on the main actor,
	 because the session asks synchronously whether to show the line. The
	 patterns are the user's while the subject is whatever a peer sent, and ICU
	 backtracks without a limit of its own, so both halves are bounded here: the
	 subject to a message's length, and the evaluation to
	 `RegularExpression.matchBudget`. A pattern that spends its whole budget
	 once is set aside until the rules change, so a flood of lines built to
	 trigger it costs one budget rather than one per line. */
	func matches(_ pattern: String, subject: String) -> Bool {
		guard exhaustedPatterns.contains(pattern) == false else { return false }
		switch RegularExpression.firstMatch(
			of: pattern, in: Self.boundedSubject(subject), withoutCase: true
		) {
		case .matched:
			return true
		case .unmatched, .invalidPattern:
			return false
		case .exceededBudget:
			exhaustedPatterns.insert(pattern)
			Self.logger.error("""
			A chat rule pattern ran out of its match budget and is skipped until the rules change: \
			\(pattern, privacy: .private)
			""")
			return false
		}
	}
}

extension MessageRuleMatcher {
	/// `text` cut to at most `subjectByteLimit` UTF-8 bytes, on a character
	/// boundary.
	static func boundedSubject(_ text: String) -> String {
		guard text.utf8.count > subjectByteLimit else { return text }
		var bytes = 0
		return String(text.prefix { character in
			bytes += character.utf8.count
			return bytes <= subjectByteLimit
		})
	}
}

// MARK: - Outcome

private extension MessageRuleMatcher {
	func outcome(of rule: MessageRule, for subject: MessageRuleSubject, session: ServerSession) -> MessageRuleOutcome {
		var outcome = MessageRuleOutcome(ruleID: rule.id, hidesMessage: rule.ignoresContent)
		if !rule.action.isEmpty {
			outcome.commands = RuleActionTemplate.commands(
				in: rule.action,
				replacing: replacements(for: subject, session: session)
			)
			if rule.logsMatch {
				outcome.log = .init(console: Self.actionLogConsoleName, text: logText(of: rule, for: subject))
			}
		}
		outcome.forward = forward(of: rule, for: subject)
		return outcome
	}

	func replacements(for subject: MessageRuleSubject, session: ServerSession) -> [String: String] {
		let author = subject.author
		var replacements: [String: String] = [
			"%_channelName_%": subject.destination?.name ?? "",
			"%_localNickname_%": session.userNickname,
			"%_networkName_%": session.networkName ?? "",
			"%_originalMessage_%": subject.text ?? "",
			"%_senderNickname_%": author.nickname,
			"%_senderUsername_%": author.username ?? "",
			"%_senderAddress_%": author.address ?? "",
			"%_senderHostmask_%": author.hostmask,
			"%_serverAddress_%": session.serverAddress ?? "",
		]
		for index in 0 ... 9 {
			replacements["%_Parameter_\(index)_%"] =
				subject.parameters.indices.contains(index) ? subject.parameters[index] : ""
		}
		return replacements
	}

	func logText(of rule: MessageRule, for subject: MessageRuleSubject) -> String {
		if let destination = subject.destination {
			String(localized: .Rules.actionLogUserInChannel(rule.title, subject.author.nickname, destination.name))
		} else {
			String(localized: .Rules.actionLogUser(rule.title, subject.author.nickname))
		}
	}

	func forward(of rule: MessageRule, for subject: MessageRuleSubject) -> MessageRuleOutcome.Forward? {
		guard !rule.forwardDestination.isEmpty, let text = subject.text else { return nil }
		switch subject.kind {
		case let .command(command):
			guard !text.isEmpty else { return nil }
			return .init(
				destination: rule.forwardDestination,
				text: String(localized: .Rules.forwardedMessage(command, text)),
				author: nil,
				kind: .debug,
				command: ""
			)
		case let .line(lineType):
			return .init(
				destination: rule.forwardDestination,
				text: text,
				author: subject.author.nickname,
				kind: lineType,
				command: lineType == .notice ? "NOTICE" : "PRIVMSG"
			)
		}
	}
}
