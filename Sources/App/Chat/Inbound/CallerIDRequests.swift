// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What ``CallerIDRequests`` needs of the session besides ``SessionContext``.
protocol CallerIDHost: SessionContext {
	func stringIsNickname(_ string: String) -> Bool
	/// Prints where the reader chose to see notices.
	func printCallerNotice(_ text: String)
	/// Shows a card about `nickname` where the notice was printed. `answered`
	/// hears whether the reader accepted the person, and nothing once the
	/// connection is gone.
	func askToAccept(_ nickname: String, answered: @escaping @MainActor (Bool) -> Void)
}

/** Caller ID, user mode `+g`: the server holds back a private message from
 someone who is not on the accept list and tells the reader who sent it.

 Each such person is printed and offered on a card, once per connection.
 `ACCEPT` goes out only for a nickname that was checked, because the name on the
 card is whatever the server said. */
final class CallerIDRequests: ConnectionScoped {
	/// The most cards that wait at one time, so a crowd cannot fill the
	/// conversation. Anyone past it is still printed with the command to type.
	static let maximumOpenCards = 3
	private static let maximumAddressLength = 150
	/// Keeps an `ACCEPT` line well inside the wire's limit: a server would cut a
	/// longer one in the middle of a nickname.
	private static let maximumArgumentBytes = 400

	private(set) weak var host: (any CallerIDHost)?
	/// The casefolded nicknames with a card on screen.
	private var open: Set<String> = []
	/// The casefolded nicknames answered on this connection, by card or command.
	private var answered: Set<String> = []

	init(host: any CallerIDHost) {
		self.host = host
	}

	/// `718 <me> <nick> <user@host> :<text>`. `false` when it names nobody that
	/// could be accepted, and the reply is printed as it came.
	func receive(_ message: Message) -> Bool {
		guard let host, message.params.count == 4 else { return false }
		let nickname = message.params[1]
		guard Self.canAccept(nickname, on: host) else { return false }

		let address = VisibleLine.make(
			from: message.params[2], maximumLength: Self.maximumAddressLength, keepsJoiners: false
		) ?? "*"
		host.printCallerNotice(String(localized: .IRC.triedToSendYouAPrivate(nickname, address)))
		ask(about: nickname, on: host)
		return true
	}

	/** `/accept`: nicknames separated by spaces or commas. `-nickname` takes one
	 off the list, and `*` asks the server for the list. */
	func perform(_ arguments: String) {
		guard let host else { return }
		let entries = arguments.split { $0 == "," || $0.isWhitespace }.map(String.init)
		let line = entries.joined(separator: ",")
		guard entries.isEmpty == false, line.utf8.count <= Self.maximumArgumentBytes,
		      entries == ["*"] || entries.allSatisfy({ Self.canAccept(Self.name(in: $0), on: host) })
		else {
			host.printDebugInformation(String(localized: .IRC.oneOrMoreArgumentsAreNot))
			return
		}

		host.send(.accept, arguments: [line])
		for entry in entries where entry != "*" {
			let key = host.casefoldNickname(Self.name(in: entry))
			if entry.hasPrefix("-") {
				answered.remove(key)
			} else {
				answered.insert(key)
			}
		}
	}

	func connectionDidReset() {
		open.removeAll()
		answered.removeAll()
	}

	func cancelScheduledWork() {}

	private func ask(about nickname: String, on host: any CallerIDHost) {
		let key = host.casefoldNickname(nickname)
		guard open.count < Self.maximumOpenCards, answered.contains(key) == false,
		      open.insert(key).inserted
		else { return }

		host.askToAccept(nickname) { [weak self] accepted in
			guard let self, open.remove(key) != nil else { return }
			/* The reader may have typed `/accept` while the card waited. */
			guard answered.insert(key).inserted, accepted, let host = self.host,
			      host.isLoggedIn, Self.canAccept(nickname, on: host)
			else { return }
			host.send(.accept, arguments: [nickname])
		}
	}

	/// The nickname an entry names, without the sign that removes it.
	private static func name(in entry: String) -> String {
		entry.hasPrefix("-") ? String(entry.dropFirst()) : entry
	}

	/** Whether `nickname` is one name and nothing else in an `ACCEPT` line.

	 A comma would add a second name, and a leading `-`, `*` or `:` means
	 something else to the server. A character that is not drawn would let the
	 card show another name than the one it accepts. */
	private static func canAccept(_ nickname: String, on host: any CallerIDHost) -> Bool {
		guard let first = nickname.first, "-*:".contains(first) == false else { return false }
		return nickname.contains(",") == false
			&& host.stringIsNickname(nickname)
			&& VisibleLine.make(from: nickname, maximumLength: nickname.count, keepsJoiners: false) == nickname
	}
}
