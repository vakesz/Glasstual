// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The names that complete a typed word, in the order Tab offers them, each
 once. Every list answers from what it is given, so none of them reads a
 setting or the selection. */
enum InputCompletionCandidates {
	private struct Candidate {
		let displayValue: String
		let comparisonValue: String
	}

	private static let serviceNames = ["NickServ", "RootServ", "OperServ", "HostServ", "ChanServ", "MemoServ"]

	/// The punctuation a nickname may be decorated with, skipped so that
	/// `_alice_` also completes from `al`.
	private static let decorations = CharacterSet(charactersIn: "^[]-_`{}\\")

	/// Commands in alphabetical order. A command is not an IRC name, so it
	/// keeps plain lowercasing.
	static func commands(_ names: [String], completing pattern: String) -> [String] {
		guard pattern.isEmpty == false else {
			return []
		}

		let candidates = names
			.sorted { $0.localizedCompare($1) == .orderedAscending }
			.map { Candidate(displayValue: $0, comparisonValue: $0.lowercased()) }

		return offered(candidates, completing: pattern) { $0.lowercased() }
	}

	/// The selected conversation's name first, then the others in the order
	/// given.
	static func channelNames(
		selected: String?,
		others: [String],
		completing pattern: String,
		caseMapping: ISupportCaseMapping
	) -> [String] {
		guard pattern.isEmpty == false else {
			return []
		}

		let fold = { IRCCaseFolding.fold($0, using: caseMapping) }
		let names = (selected.map { [$0] } ?? []) + others
		let candidates = names.map { Candidate(displayValue: $0, comparisonValue: fold($0)) }

		return offered(candidates, completing: pattern, fold: fold)
	}

	/** The members of a channel, followed by the names one addresses that are
	 not in it: the services, then `otherNames`.

	 The weights of `members` have to be decayed already. */
	static func nicknames(
		of members: [Member],
		completing pattern: String,
		caseMapping: ISupportCaseMapping,
		favoringServerStaff: Bool,
		otherNames: [String]
	) -> [String] {
		let fold = { IRCCaseFolding.fold($0, using: caseMapping) }
		let sortedMembers: [Member]
		let priorityMember: Member?

		if pattern.isEmpty {
			/* With no search pattern the list reads alphabetically and only
			 the single most highly weighted user is lifted to the top — and
			 only when one user genuinely outweighs the others. */
			sortedMembers = members.sorted { left, right in
				left.user.nickname.caseInsensitiveCompare(right.user.nickname) == .orderedAscending
			}
			priorityMember = mostWeightedMember(of: members)
		} else {
			/* With a search pattern the whole list is ordered by conversation
			 weight, so there is no separate priority candidate. The ordering is
			 the one the member list uses. */
			sortedMembers = Member.sortedByConversationWeight(members, favoringServerStaff: favoringServerStaff)
			priorityMember = nil
		}

		var candidates: [Candidate] = []
		var comparisonValues: Set<String> = []

		func addNickname(_ nickname: String, includeTrimmedVariant: Bool) {
			let comparisonValue = fold(nickname)
			candidates.append(Candidate(displayValue: nickname, comparisonValue: comparisonValue))
			comparisonValues.insert(comparisonValue)

			guard includeTrimmedVariant,
			      let trimmedNickname = trimNickname(nickname),
			      nickname != trimmedNickname
			else {
				return
			}

			let trimmedComparisonValue = fold(trimmedNickname)

			if comparisonValues.insert(trimmedComparisonValue).inserted {
				candidates.append(Candidate(displayValue: nickname, comparisonValue: trimmedComparisonValue))
			}
		}

		let includeTrimmedNicknames = !pattern.isEmpty

		if let priorityMember {
			addNickname(priorityMember.user.nickname, includeTrimmedVariant: includeTrimmedNicknames)
		}

		for member in sortedMembers where member.id != priorityMember?.id {
			addNickname(member.user.nickname, includeTrimmedVariant: includeTrimmedNicknames)
		}

		/* None of these is in the channel, so none of them belongs in the cycle
		 the reader walks by pressing Tab on an empty word: that offered
		 "NickServ" and the application's own name between two people who are
		 actually in the room. Once something has been typed they are worth
		 completing -- a service name and the network's name are both things one
		 addresses -- so they join the list only then. */
		if pattern.isEmpty == false {
			for nickname in serviceNames + otherNames {
				addNickname(nickname, includeTrimmedVariant: false)
			}
		}

		return offered(candidates, completing: pattern, fold: fold)
	}

	/// The candidates that begin with `pattern`, each name once: a service that
	/// is also a member of the channel is one name.
	private static func offered(
		_ candidates: [Candidate],
		completing pattern: String,
		fold: (String) -> String
	) -> [String] {
		let pattern = fold(pattern)
		var seen: Set<String> = []

		return candidates
			.filter { pattern.isEmpty || $0.comparisonValue.hasPrefix(pattern) }
			.map(\.displayValue)
			.filter { seen.insert(fold($0)).inserted }
	}

	/// The member whose conversation weight is strictly greater than at least
	/// one other member's, if any.
	///
	/// `nil` when every member carries the same weight: there is then no
	/// "most highly weighted" user and the alphabetical order stands alone.
	private static func mostWeightedMember(of members: [Member]) -> Member? {
		let weighted = members.map { (member: $0, weight: $0.totalWeight) }

		guard let heaviest = weighted.reduce(nil, { best, next -> (member: Member, weight: Double)? in
			guard let best else {
				return next
			}

			return next.weight > best.weight ? next : best
		}), weighted.contains(where: { $0.weight < heaviest.weight }) else {
			return nil
		}

		return heaviest.member
	}

	/// The nickname from its first character that is not decoration, or `nil`
	/// when it is decoration only.
	private static func trimNickname(_ nickname: String) -> String? {
		let trimmed = nickname.unicodeScalars.drop(while: decorations.contains)

		return trimmed.isEmpty ? nil : String(trimmed)
	}
}
