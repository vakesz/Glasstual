// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The compiled form of one address-book hostmask, under one casemapping. */
nonisolated struct AddressBookEntryMatcher: Sendable {
	private let globTokens: [HostmaskGlobToken]?
	private let caseMapping: ISupportCaseMapping

	/// `caseMapping` is the one of the connection the hostmasks come from. The
	/// default is what a server that advertises none is assumed to use.
	init(
		entryType: AddressBookEntryKind,
		hostmask: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) {
		self.caseMapping = caseMapping

		switch entryType {
		case .ignore:
			globTokens = HostmaskGlob.compile(hostmask, caseMapping: caseMapping)
		case .userTracking:
			/* A tracking entry names a person, so it matches that nickname at
			 whatever user@host they connect from. */
			let mask = Self.escapedGlobLiteral(Self.nickname(from: hostmask)) + "!*@*"
			globTokens = HostmaskGlob.compile(mask, caseMapping: caseMapping)
		case .mixed:
			globTokens = nil
		}
	}

	func matches(hostmask: String) -> Bool {
		guard let globTokens else {
			return false
		}

		return HostmaskGlob.matches(
			tokens: globTokens,
			subject: hostmask,
			caseMapping: caseMapping
		)
	}

	/// `value` as a mask that matches itself: a nickname the user typed is a
	/// literal, so a glob metacharacter in it must not become a wildcard.
	static func escapedGlobLiteral(_ value: String) -> String {
		var escaped = ""

		for character in value {
			if character == "*" || character == "?" || character == "\\" {
				escaped.append("\\")
			}

			escaped.append(character)
		}

		return escaped
	}

	static func nickname(from hostmask: String) -> String {
		guard let separator = hostmask.firstIndex(of: "!") else {
			return hostmask
		}

		return String(hostmask[..<separator])
	}
}
