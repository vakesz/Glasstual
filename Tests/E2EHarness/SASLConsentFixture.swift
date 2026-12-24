import Foundation

/** The server side of the credential-consent prompt.

 The client has a server password and a SASL password and does not validate
 the certificate, so before anything that would carry a password goes out it
 asks its user (`ServerSession+RegistrationGate.swift`). Nothing is sent before
 the answer, not even `CAP LS`: the GUI scenario checks that the peer has
 received no line while the question is on screen, and this fixture checks the
 order and content of what follows.

 - Send Password: `CAP LS`, `PASS` with the server secret, `NICK`, `USER`, then
 SASL `PLAIN` with the account secret, then `CAP END`.
 - Don't Send: `CAP LS`, `NICK`, `USER` and `CAP END`; no `PASS` and no SASL.

 The secrets are synthetic and no line, payload or failure message is ever
 printed; a failure names the shape of what went wrong and nothing it carried. */
struct SASLConsentFixture: ScriptedFixture {
	/// What the user is expected to answer when the client asks.
	enum Answer {
		case decline
		case send
	}

	/// Not credentials for anything. The harness types them into the client's
	/// Server Properties and this fixture looks for them on the wire.
	static let secret = "E2E_SASL_SYNTHETIC_SECRET"
	static let serverSecret = "E2E_SERVER_SYNTHETIC_SECRET"
	static let account = "e2euser"

	/// What `AUTHENTICATE` carries when PLAIN sends the secret: authorization
	/// identity, authentication identity and password, split by NUL.
	static var expectedPayload: String {
		Data("\(account)\0\(account)\0\(secret)".utf8).base64EncodedString()
	}

	/// The one `AUTHENTICATE` exchange, apart from registration so one line can
	/// be offered to both.
	private struct Exchange {
		var awaitingPayload = false
		var payloadCount = 0
		var payloadMatched = false

		mutating func receive(_ line: String, acknowledged: Bool) throws -> [String]? {
			guard line.hasPrefix("AUTHENTICATE ") else { return nil }
			guard acknowledged, payloadCount == 0 else { throw SASLConsentFixture.unexpected("AUTHENTICATE") }
			guard awaitingPayload else {
				guard line == "AUTHENTICATE PLAIN" else { throw SASLConsentFixture.unexpected("mechanism") }
				awaitingPayload = true
				return ["AUTHENTICATE +"]
			}
			payloadCount += 1
			guard line == "AUTHENTICATE " + SASLConsentFixture.expectedPayload else {
				throw HarnessFailure.assertion("The AUTHENTICATE payload was not the expected credentials; payload withheld")
			}
			awaitingPayload = false
			payloadMatched = true
			return [
				":e2e.local 900 e2euser e2euser!e2euser@localhost e2euser :You are now logged in as e2euser",
				":e2e.local 903 e2euser :SASL authentication successful",
			]
		}
	}

	let answer: Answer
	var registration: CapabilityRegistration
	private var exchange = Exchange()
	private var passCount = 0

	init(answer: Answer) {
		self.answer = answer
		registration = CapabilityRegistration(offer: ["sasl=PLAIN"], required: answer == .send ? ["sasl"] : [])
	}

	/// Everything these scenarios exercise happens during registration.
	var finished: Bool {
		registration.isRegistered && evidence == expectedEvidence
	}

	/// What the scenario checks once the client has registered, in one line
	/// with no payload in it.
	var evidence: String {
		"pass=\(passCount) payloads=\(exchange.payloadCount) matched=\(exchange.payloadMatched)"
	}

	var expectedEvidence: String {
		switch answer {
		case .decline: "pass=0 payloads=0 matched=false"
		case .send: "pass=1 payloads=1 matched=true"
		}
	}

	mutating func register(_ line: String) throws -> [String] {
		try checkForLeaks(line)
		if line == "PASS \(Self.serverSecret)" || line == "PASS :\(Self.serverSecret)" {
			guard answer == .send, registration.listed, registration.sawNick == false, passCount == 0 else {
				throw HarnessFailure.assertion("PASS reached the peer out of order or without consent; payload withheld")
			}
			passCount += 1
			return []
		}
		if line.hasPrefix("NICK "), answer == .send, passCount == 0 {
			throw Self.unexpected("NICK before PASS")
		}
		if line.hasPrefix("CAP REQ ") {
			guard answer == .send, registration.sawUser else {
				throw HarnessFailure.assertion("SASL was requested out of order or after the user declined; payload withheld")
			}
		}
		if line == "CAP END" || line == "CAP :END", answer == .send, exchange.payloadMatched == false {
			throw Self.unexpected("CAP END before the payload")
		}
		var exchange = exchange
		defer { self.exchange = exchange }
		let acknowledged = registration.acknowledged.contains("sasl")
		return try registration.receive(line) { try exchange.receive($0, acknowledged: acknowledged) }
	}

	/// Nothing after registration is this fixture's to answer, but a secret in
	/// any of it is a leak.
	mutating func receive(_ line: ClientLine, pongSeen _: Bool) throws -> [String]? {
		try checkForLeaks(line.text)
		return nil
	}

	/// A secret anywhere but in the one place the Send answer allows it is a
	/// leak, whatever command carried it.
	private func checkForLeaks(_ line: String) throws {
		let carriesAccountSecret = line.contains(Self.secret) || line.contains(Self.expectedPayload)
		if carriesAccountSecret, !(answer == .send && exchange.awaitingPayload && line.hasPrefix("AUTHENTICATE ")) {
			throw HarnessFailure.assertion("The account secret reached the peer outside the permitted payload; payload withheld")
		}
		if line.contains(Self.serverSecret), !(answer == .send && registration.isRegistered == false && line.hasPrefix("PASS ")) {
			throw HarnessFailure.assertion("The server secret reached the peer outside PASS; payload withheld")
		}
	}

	private static func unexpected(_ what: String) -> HarnessFailure {
		.assertion("Unexpected \(what) in the credential consent exchange; payload withheld")
	}
}
