// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Which messages to a network service carry a credential, and masking it.

 Services differ in their syntax but share the shape of it: a verb, and then
 the account, password or code the verb needs. */
nonisolated extension WireRedaction {
	private static let sensitiveServiceVerbs: Set<String> = [
		"AUTH", "CONFIRM", "GHOST", "GROUP", "IDENTIFY", "LOGIN", "PASSWD", "PASSWORD", "RECOVER",
		"REGAIN", "REGISTER", "RELEASE", "RESETPASS", "SENDPASS", "SET", "SETPASS", "SIDENTIFY",
	]

	/// Services whose names do not end in "serv", such as QuakeNet's Q and L,
	/// Undernet's X and DareNET's N.
	private static let otherServiceNames: Set<String> = ["c", "l", "n", "q", "themis", "x"]

	/// The short commands servers offer for messaging a service.
	private static let serviceNamesByAlias = [
		"NS": "NickServ", "CS": "ChanServ", "OS": "OperServ",
		"HS": "HostServ", "BS": "BotServ", "MS": "MemoServ",
	]

	private static let bouncerServiceName = "bouncerserv"
	private static let bouncerPasswordFlags = ["-pass", "--pass", "-password", "--password"]

	public static func targetLooksLikeService(_ target: String?) -> Bool {
		guard let name = target.map(serviceNickname(inTarget:)), name.isEmpty == false else {
			return false
		}

		return name.hasSuffix("serv") || otherServiceNames.contains(name)
	}

	/// The service a wire command messages, or `nil` when it is not a service's
	/// command.
	public static func serviceName(forCommand command: String) -> String? {
		serviceNamesByAlias[command.uppercased()] ?? (targetLooksLikeService(command) ? command : nil)
	}

	/// The message with its credentials masked, when `target`, which may be a
	/// comma-separated list, names a service. A message to anybody else comes
	/// back as it is.
	public static func redactedServiceMessage(_ message: String, sentTo target: String?) -> String {
		guard let target else {
			return message
		}

		return pieces(of: target, separatedBy: ",").filter(targetLooksLikeService).reduce(message) { message, service in
			serviceNickname(inTarget: service) == bouncerServiceName
				? redactedBouncerServiceMessage(message)
				: redactedMessageToNamedService(message)
		}
	}

	/** Masks everything behind the verb that takes a credential.

	 The verb is the first word, or the second where a service groups its
	 commands by what they act on: `NICK REGISTER password email`. */
	private static func redactedMessageToNamedService(_ message: String) -> String {
		let tokens = pieces(of: message, separatedBy: " ")
		let words = tokens.indices.filter { tokens[$0].isEmpty == false }

		guard var visibleWordCount = words.prefix(2).firstIndex(where: { index in
			sensitiveServiceVerbs.contains(tokens[index].uppercased())
		}).map({ $0 + 1 }) else {
			return message
		}

		// Of everything `SET` changes, only the password is a secret.
		if tokens[words[visibleWordCount - 1]].uppercased() == "SET" {
			guard words.count > visibleWordCount, tokens[words[visibleWordCount]].uppercased() == "PASSWORD" else {
				return message
			}

			visibleWordCount += 1
		}

		return masking(tokens, after: words[visibleWordCount - 1] + 1)
	}

	/** Masks a password given to soju's BouncerServ, whose commands take flags:
	 `network create -addr host -pass secret`, or `sasl set-plain user secret`.

	 Everything behind the flag goes, not only the next word: a quoted password
	 can hold spaces and dashes. */
	private static func redactedBouncerServiceMessage(_ message: String) -> String {
		var tokens = pieces(of: message, separatedBy: " ")

		for (index, token) in tokens.enumerated() {
			let flag = pieces(of: token, separatedBy: "=")[0]
			let isPasswordFlag = bouncerPasswordFlags.contains(flag.lowercased())

			if isPasswordFlag, flag != token {
				tokens[index] = "\(flag)=\(credentialMask)"
			}
			if isPasswordFlag || token.lowercased() == "set-plain" {
				return masking(tokens, after: index + 1)
			}
		}

		return message
	}

	/// `tokens` as one message again, with every one past the first
	/// `visibleCount` masked. Empty tokens stay, so the spacing does too.
	static func masking(_ tokens: [String], after visibleCount: Int) -> String {
		tokens.enumerated().map { index, token in
			index < visibleCount || token.isEmpty ? token : credentialMask
		}.joined(separator: " ")
	}

	/// The lowercased nickname of a target that may be written `Q@server`.
	private static func serviceNickname(inTarget target: String) -> String {
		pieces(of: target, separatedBy: "@")[0].lowercased()
	}
}
