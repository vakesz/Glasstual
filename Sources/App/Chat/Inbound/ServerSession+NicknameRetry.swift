// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

enum NicknameRetryPolicy {
	static let fallbackNickname = "0"

	/** How many nicknames the session tries before it stops asking.

	 Ten is a full alternate list and several rounds of padding behind it, which
	 is more than a server refusing one name in use needs. What it stops is the
	 server that refuses every name — a `NICKLEN` the session cannot satisfy, a
	 ban on the whole family of names, or services holding them — where each
	 432/433 would produce another NICK until one side gave up on the
	 connection. */
	static let maximumAttempts: UInt = 10

	static func alternate(at attempt: UInt, from nicknames: [String]) -> String? {
		guard attempt < nicknames.count else { return nil }
		return nicknames[Int(attempt)]
	}

	static func padded(_ nickname: String?, maximumLength: UInt) -> String {
		guard let nickname,
		      let padded = nickname.padNickname(
		      	withCharacter: 95,
		      	maximumLength: maximumLength
		      )
		else { return fallbackNickname }
		return padded
	}
}

extension ServerSession {
	func receiveNicknameCollisionError() {
		guard isConnected, !isLoggedIn else { return }
		printDebugInformation(
			toConsole: String(localized: .IRC.cannotUseNicknameTryingAnother(registration.nicknameRetry.sentNickname ?? ""))
		)

		/* Past the ceiling the session says so once and waits: the count is reset
		 when the user's own /nick lands, so asking again is what starts it over. */
		guard registration.nicknameRetry.attempt < NicknameRetryPolicy.maximumAttempts else {
			if registration.nicknameRetry.attempt == NicknameRetryPolicy.maximumAttempts {
				registration.nicknameRetry.attempt += 1
				printDebugInformation(toConsole: String(localized: .IRC.nicknameRetriesExhausted))
			}

			return
		}

		if let nickname = NicknameRetryPolicy.alternate(
			at: registration.nicknameRetry.attempt,
			from: config.alternateNicknames
		) {
			registration.nicknameRetry.sentNickname = nickname
			changeNickname(nickname)
		} else {
			tryAnotherNickname()
		}
		registration.nicknameRetry.attempt += 1
	}

	/** The length to pad a retried nickname to.

	 The server's own `NICKLEN` where it has advertised one: a longer nickname
	 is refused with another 432, and the retry would spend its attempts on it. */
	private var nicknameRetryMaximumLength: UInt {
		guard supportInfo.configurationReceived, supportInfo.maximumNicknameLength > 0 else {
			return UInt(ProtocolLimits.defaultNicknameMaximumLength)
		}

		return supportInfo.maximumNicknameLength
	}

	func tryAnotherNickname() {
		guard isConnected, !isLoggedIn else { return }
		let nickname = NicknameRetryPolicy.padded(
			registration.nicknameRetry.sentNickname,
			maximumLength: nicknameRetryMaximumLength
		)
		registration.nicknameRetry.sentNickname = nickname
		changeNickname(nickname)
	}
}
