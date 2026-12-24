import Foundation

/** The server side of Ban Account.

 Registration offers `account-notify`, and the welcome's ISUPPORT announces
 `ACCOUNTEXTBAN`, so the client knows both how to write an account ban and
 which account a member is logged in to. In `#e2e` the client is an operator,
 `fixture` is logged in to `fixtureaccount` and `noaccount` is not. The one
 ban the peer accepts is `MODE #e2e +b ~account:fixtureaccount`. */
struct BanAccountFixture: ScriptedFixture {
	static let member = "fixture"
	static let account = "fixtureaccount"
	static let memberWithoutAccount = "noaccount"
	static let expectedBan = "MODE \(ScriptedChannel.name) +b ~account:\(account)"

	var registration = CapabilityRegistration(
		offer: ["account-notify"],
		support: "PREFIX=(ov)@+ CHANMODES=b,k,l,imnpst EXTBAN=~,a ACCOUNTEXTBAN=account"
	)
	private var channel = ScriptedChannel()
	/// Whether the client sent ``expectedBan``.
	private var banned = false

	var finished: Bool {
		banned
	}

	var evidence: String {
		"banned=\(banned)"
	}

	static let expectedEvidence = "banned=true"

	mutating func receive(_ line: ClientLine, pongSeen: Bool) throws -> [String]? {
		if let response = try channel.receive(
			line.text,
			pongSeen: pongSeen,
			members: "@e2euser \(Self.member) \(Self.memberWithoutAccount)",
			burst: [
				":\(Self.member)!\(Self.member)@localhost ACCOUNT \(Self.account)",
				":\(Self.member)!\(Self.member)@localhost PRIVMSG #e2e :E2E_CHANNEL_READY",
			]
		) {
			return response
		}
		guard line.text.hasPrefix("MODE \(ScriptedChannel.name) +b ") else { return nil }
		guard channel.joined, banned == false, line.text == Self.expectedBan else {
			throw HarnessFailure.assertion("Ban Account sent an unexpected ban; payload withheld")
		}
		banned = true
		return [":e2euser!e2euser@localhost \(Self.expectedBan)"]
	}
}
