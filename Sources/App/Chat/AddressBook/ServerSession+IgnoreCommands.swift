// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	/// `/ignore` and `/unignore`: by mask, number or flags as typed, and by the
	/// member's own mask for the nickname of someone here.
	func dispatchIgnoreCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		let isIgnore = command == .ignore
		if let request = IgnoreCommandRequest(command: command, arguments: parsed.arguments.rest) {
			performIgnoreCommand(request)
			return
		}
		var arguments = parsed.arguments
		let nickname = arguments.next()
		guard nickname.isEmpty == false, targetConversation != nil, let member = findUser(nickname) else {
			/* In the conversation style the address book is edited here rather
			 than opened: a nickname nobody here uses is ignored by its mask. */
			if environment.settings.interactionStyle == .conversation {
				switch (nickname.isEmpty, isIgnore) {
				case (true, true): performIgnoreCommand(.list)
				case (true, false): printInvalidSyntaxMessage(for: parsed.command)
				case (false, true): performIgnoreCommand(.ignore(mask: "\(nickname)!*@*", flags: [:]))
				case (false, false): performIgnoreCommand(.unignoreMask("\(nickname)!*@*"))
				}
				return
			}
			menu?.showServerPropertiesSheet(
				for: self,
				selection: isIgnore ? .newIgnoreEntry(hostmask: nickname) : .addressBook
			)
			return
		}
		if isIgnore {
			ignoreMember(member)
		} else {
			unignoreMember(member)
		}
	}

	private func ignoreMember(_ member: User) {
		guard findIgnores(forHostmask: hostmask(of: member)).isEmpty else {
			printDebugInformation(String(localized: .IRC.ignoreAlreadyExistsThatMatches(member.nickname)))
			return
		}
		performIgnoreCommand(.ignore(mask: banMask(for: member), flags: [:]))
	}

	private func unignoreMember(_ member: User) {
		let matches = findIgnores(forHostmask: hostmask(of: member))
		guard let match = matches.first else {
			printDebugInformation(String(localized: .IRC.noIgnoresCouldBeFound(member.nickname)))
			return
		}
		guard matches.count == 1 else {
			printDebugInformation(String(localized: .IRC.cannotRemoveIgnoreForBecauseGlasstual(member.nickname)))
			return
		}
		/* By its place in the list: a mute can be stored under the same mask. */
		guard let index = ignoreEntries.firstIndex(where: { $0.uniqueIdentifier == match.uniqueIdentifier }) else { return }
		performIgnoreCommand(.unignoreNumber(index + 1))
	}

	private func hostmask(of member: User) -> String {
		member.hostmask ?? "\(member.nickname)!*@*"
	}

	/// The entries `/ignore list` numbers.
	private var ignoreEntries: [AddressBookEntry] {
		config.ignoreList.filter { $0.entryType == .ignore }
	}

	/// Carries out an `/ignore` or `/unignore` that names a mask, a number,
	/// flags or `list`.
	func performIgnoreCommand(_ request: IgnoreCommandRequest) {
		let ignores = ignoreEntries
		var mutableConfig = config
		switch request {
		case .list:
			guard ignores.isEmpty == false else {
				printDebugInformation(String(localized: .IRC.ignoreListEmpty(name)))
				return
			}
			printDebugInformation(String(localized: .IRC.ignoreListHeader(name)))
			for (index, entry) in ignores.enumerated() {
				let flags = IgnoreFlag.allCases.filter { $0.isSet(in: entry) }.map(\.rawValue).joined(separator: " ")
				printDebugInformation(String(localized: .IRC.ignoreListEntry(index + 1, entry.hostmask, flags)))
			}
			return
		case let .unknownFlag(word):
			let known = IgnoreFlag.allCases.map { "+\($0.rawValue)" }.joined(separator: " ")
			printDebugInformation(String(localized: .IRC.ignoreUnknownFlag(word, known)))
			return
		case let .ignore(mask, flags):
			var entry = mutableConfig.ignoreList.first {
				$0.entryType == .ignore && $0.hostmask.caseInsensitiveCompare(mask) == .orderedSame
			} ?? AddressBookEntry.newIgnoreEntry(forHostmask: mask)
			// An entry that only mutes is stored under the mask and ignores nothing yet.
			if entry.ignoresEvents == false {
				entry.ignoreEverything()
			}
			for (flag, enabled) in flags {
				flag.set(enabled, on: &entry)
			}
			if let index = mutableConfig.ignoreList.firstIndex(where: { $0.uniqueIdentifier == entry.uniqueIdentifier }) {
				mutableConfig.ignoreList[index] = entry
			} else {
				mutableConfig.ignoreList.append(entry)
			}
			printDebugInformation(String(localized: .IRC.ignoreSaved(entry.hostmask)))
		case let .unignoreMask(mask):
			guard let entry = ignores.first(where: { $0.hostmask.caseInsensitiveCompare(mask) == .orderedSame }) else {
				printDebugInformation(String(localized: .IRC.ignoreNotFound(mask)))
				return
			}
			mutableConfig.ignoreList.removeAll { $0.uniqueIdentifier == entry.uniqueIdentifier }
			printDebugInformation(String(localized: .IRC.ignoreRemoved(entry.hostmask)))
		case let .unignoreNumber(number):
			guard ignores.indices.contains(number - 1) else {
				printDebugInformation(String(localized: .IRC.ignoreNotFound(String(number))))
				return
			}
			let entry = ignores[number - 1]
			mutableConfig.ignoreList.removeAll { $0.uniqueIdentifier == entry.uniqueIdentifier }
			printDebugInformation(String(localized: .IRC.ignoreRemoved(entry.hostmask)))
		}
		updateConfig(mutableConfig)
		chatSession?.save()
	}
}
