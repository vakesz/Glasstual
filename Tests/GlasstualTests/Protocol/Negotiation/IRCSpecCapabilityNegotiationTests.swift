// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// IRCv3 `capability-negotiation` (version 3.2, the `CAP LS 302` form).
@Suite("IRCv3 capability negotiation")
@MainActor
struct IRCSpecCapabilityNegotiationTests {
	private func session(nickname: String = "me", password: String? = nil) -> TestServerSession {
		TestServerSession(
			configDictionary: ["nickname": nickname, "username": nickname],
			nicknamePassword: password,
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
	}

	private func receive(_ line: String, on session: TestServerSession) throws {
		let message = try #require(Message(line: line, on: session))

		session.handleCapabilityOrAuthenticationRequest(message)
	}

	private func capabilityCommands(of session: TestServerSession) -> [String] {
		session.sentCapabilityCommands.compactMap { $0 as? String }
	}

	// MARK: - CAP LS

	@Test("Wire CAP facts lose withdrawn dependencies without erasing SASL or ISUPPORT")
	func wireProjectionSeparatesFacts() {
		let session = session(password: "secret")
		session.setConnectionTransportForTesting(.connected)
		let socket = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = socket
		session.forwardsProcessedMessages = true
		func receive(_ line: String) {
			session.connectionDidReceive(line)
		}
		receive(":server 005 me MONITOR=100 :supported")
		receive("CAP * LS :sasl=PLAIN")
		receive("CAP me ACK :batch message-tags server-time draft/chathistory labeled-response sasl example/unknown")
		receive(":server 903 me :Authenticated")
		#expect(session.isCapabilityEnabled(.chatHistory))
		#expect(session.enabledCapabilitiesStringValue.contains("example/unknown"))
		receive("CAP me DEL :message-tags batch sasl")
		#expect(session.isCapabilityEnabled(.chatHistory) == false)
		#expect(session.isCapabilityEnabled(.labeledResponse) == false)
		#expect(session.isCapabilityEnabled(.monitorCommand))
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL))
		#expect(session.isCapabilityEnabled(.saslGeneric) == false)
		#expect(session.enabledCapabilityNames.contains("sasl") == false)
		receive("CAP me NEW :message-tags batch")
		receive("CAP me ACK :message-tags batch")
		#expect(session.isCapabilityEnabled(.chatHistory))
		#expect(session.isCapabilityEnabled(.labeledResponse))
	}

	@Test("ISUPPORT legacy facts and CAP names survive each other's withdrawal")
	func legacyFactsAreIndependent() {
		let session = session()
		session.setConnectionTransportForTesting(.connected)
		// PROTOCTL waits for registration, so the facts are recorded once registered.
		session.isLoggedIn = true
		let socket = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = socket
		session.forwardsProcessedMessages = true
		func receive(_ line: String) {
			session.connectionDidReceive(line)
		}
		receive("CAP me ACK :multi-prefix userhost-in-names")
		receive(":server 005 me NAMESX UHNAMES MONITOR=100 WATCH=100 :supported")
		receive("CAP me DEL :multi-prefix userhost-in-names")
		#expect(session.isCapabilityEnabled([.multiPrefix, .userhostInNames, .monitorCommand, .watchCommand]))
		#expect(session.enabledCapabilityNames.isEmpty)
		receive("CAP me ACK :userhost-in-names")
		// A DEL capability needs a new advertisement before another ACK can enable it.
		receive("CAP me NEW :userhost-in-names")
		receive("CAP me ACK :userhost-in-names")
		receive(":server 005 me -NAMESX -UHNAMES -MONITOR -WATCH :withdrawn")
		#expect(session.isCapabilityEnabled(.userhostInNames))
		#expect(session.isCapabilityEnabled(.multiPrefix) == false)
		#expect(session.supportsAdvancedTracking == false)
	}

	@Test("DEL answers an outstanding request, and the stale ACK cannot resurrect it")
	func withdrawalAnswersOutstandingRequest() {
		let session = session()
		session.setConnectionTransportForTesting(.connected)
		session.isLoggedIn = true
		let socket = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = socket
		session.forwardsProcessedMessages = true
		func receive(_ line: String) {
			session.connectionDidReceive(line)
		}
		receive("CAP me NEW :batch")
		// `labeled-response` needs an acknowledged `batch`, so it waits.
		receive("CAP me NEW :labeled-response")
		#expect(capabilityCommands(of: session) == ["REQ batch"])

		receive("CAP me DEL :batch")
		#expect(session.capabilityNegotiation.outstandingRequests.isEmpty)
		#expect(capabilityCommands(of: session) == ["REQ batch"])

		// The answer to the withdrawn request arrives late and changes nothing.
		receive("CAP me ACK :batch")
		#expect(session.isCapabilityEnabled(.batch) == false)
		#expect(capabilityCommands(of: session) == ["REQ batch"])

		receive("CAP me NEW :batch")
		#expect(capabilityCommands(of: session) == ["REQ batch", "REQ batch"])
		receive("CAP me ACK :batch")
		#expect(session.isCapabilityEnabled(.batch))
		#expect(capabilityCommands(of: session).last == "REQ labeled-response")
		receive("CAP me ACK :labeled-response")
		#expect(session.labeledResponseTrackingEnabled())
	}

	/// A server that answers nothing must not stop `CAP END`: with the requests
	/// pipelined, the only thing holding registration open is an outstanding
	/// answer, and a `CAP DEL` of the name counts as one.
	@Test("A withdrawal of the last outstanding request releases CAP END")
	func withdrawalOfLastOutstandingRequestEndsNegotiation() throws {
		let session = session()

		try receive("CAP * LS :away-notify", on: session)
		#expect(capabilityCommands(of: session) == ["REQ away-notify"])

		try receive("CAP * DEL :away-notify", on: session)

		#expect(session.capabilityNegotiation.outstandingRequests.isEmpty)
		#expect(capabilityCommands(of: session) == ["REQ away-notify", "END"])
	}

	/// Requests are sent together rather than one at a time, so a capability
	/// the server simply never answers cannot hold up the ones it would have
	/// granted. What bounds an unanswered request is the registration timeout,
	/// not the negotiation.
	@Test("Every eligible request goes out before any answer arrives")
	func eligibleRequestsArePipelined() throws {
		let session = session()

		try receive("CAP * LS :away-notify multi-prefix setname", on: session)

		#expect(capabilityCommands(of: session) == ["REQ away-notify multi-prefix setname"])

		// Two of the three are answered; the third still holds CAP END.
		try receive("CAP me ACK :away-notify", on: session)
		try receive("CAP me NAK :setname", on: session)

		#expect(capabilityCommands(of: session).contains("END") == false)
		#expect(session.capabilityNegotiation.outstandingRequests == ["multi-prefix"])

		try receive("CAP me ACK :multi-prefix", on: session)

		#expect(capabilityCommands(of: session).last == "END")
		#expect(session.isCapabilityEnabled([.awayNotify, .multiPrefix]))
		#expect(session.isCapabilityEnabled(.setName) == false)
	}

	/// Answers may come back in any order, and each is matched to its request
	/// by name rather than by arrival.
	@Test("Answers are matched by name, not by the order they arrive")
	func answersAreMatchedByName() throws {
		let session = session()

		try receive("CAP * LS :away-notify multi-prefix setname", on: session)
		try receive("CAP me ACK :setname", on: session)
		try receive("CAP me ACK :multi-prefix", on: session)

		#expect(session.capabilityNegotiation.outstandingRequests == ["away-notify"])
		#expect(capabilityCommands(of: session).contains("END") == false)

		try receive("CAP me NAK :away-notify", on: session)

		#expect(capabilityCommands(of: session).last == "END")
		#expect(session.isCapabilityEnabled([.setName, .multiPrefix]))
	}

	/// `CAP NEW` during negotiation adds to the same pass: the new name is
	/// requested at once and joins the outstanding set that gates `CAP END`.
	@Test("CAP NEW during negotiation joins the same pass")
	func newDuringNegotiationJoinsTheSamePass() throws {
		let session = session()

		try receive("CAP * LS :away-notify", on: session)
		try receive("CAP * NEW :multi-prefix", on: session)

		#expect(capabilityCommands(of: session) == ["REQ away-notify", "REQ multi-prefix"])

		try receive("CAP me ACK :away-notify", on: session)

		#expect(capabilityCommands(of: session).contains("END") == false)

		try receive("CAP me ACK :multi-prefix", on: session)

		#expect(capabilityCommands(of: session) == ["REQ away-notify", "REQ multi-prefix", "END"])
	}

	@Test("A NAK dependency blocks its dependents and CAP END is emitted only once")
	func rejectedDependencyDoesNotDeadlockOrRepeatEnd() throws {
		let session = session()
		try receive("CAP * LS :batch labeled-response", on: session)
		try receive("CAP * NAK :batch", on: session)
		try receive("CAP * DEL :labeled-response", on: session)
		#expect(capabilityCommands(of: session) == ["REQ batch", "END"])
		#expect(session.capabilityNegotiation.outstandingRequests.isEmpty)
	}

	@Test("NEW and DEL during a continued LS update the offer without sending premature requests")
	func listingInterleavesWithNotifications() throws {
		let session = session()
		try receive("CAP * LS * :message-tags", on: session)
		try receive("CAP * NEW :labeled-response", on: session)
		try receive("CAP * DEL :message-tags", on: session)
		#expect(capabilityCommands(of: session).isEmpty)
		try receive("CAP * LS :away-notify", on: session)
		#expect(capabilityCommands(of: session) == ["REQ away-notify"])
		#expect(session.capabilityNegotiation.outstandingRequests == ["away-notify"])
		try receive("CAP * ACK :away-notify", on: session)
		#expect(capabilityCommands(of: session) == ["REQ away-notify", "END"])
	}

	/// capability-negotiation §"The CAP LS subcommand": with version 302 the
	/// server may split the list over several lines, marking every line but
	/// the last with a lone `*` before the trailing parameter. Nothing may be
	/// requested until the last line lands.
	@Test("CAP LS 302: a multi-line list is requested only once it is complete")
	func multiLineCapabilityListIsHeldUntilComplete() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS * :multi-prefix away-notify", on: session)

		#expect(capabilityCommands(of: session).isEmpty)

		try receive(":irc.example.net CAP * LS * :server-time", on: session)

		#expect(capabilityCommands(of: session).isEmpty)

		try receive(":irc.example.net CAP * LS :message-tags", on: session)

		#expect(capabilityCommands(of: session).isEmpty == false)
		#expect(session.capabilityNegotiation.outstandingRequests.isEmpty == false)
	}

	/// capability-negotiation §"Capability values": with 302 a capability may
	/// carry `=`-delimited values, and the values are comma-separated. The
	/// capability name is what identifies it, values are extra.
	@Test("CAP LS 302: a capability may carry comma-separated values")
	func capabilityValuesAreParsed() {
		let offered = CapabilityRegistry.parseCapabilityList(
			"sasl=PLAIN,EXTERNAL multi-prefix draft/chathistory=50 sts=duration=300,port=6697"
		)

		#expect(offered["sasl"] == ["PLAIN", "EXTERNAL"])
		#expect(offered["multi-prefix"] == [])
		#expect(offered["draft/chathistory"] == ["50"])
		#expect(offered["sts"] == ["duration=300", "port=6697"])
	}

	/// capability-negotiation: "Capability names are case-sensitive." A name
	/// that matches is therefore already the spelling to echo back.
	@Test("CAP REQ echoes the name the server advertised")
	func requestsEchoTheAdvertisedSpelling() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :multi-prefix", on: session)

		#expect(capabilityCommands(of: session) == ["REQ multi-prefix"])
	}

	/// Case-sensitivity cuts both ways: `Multi-Prefix` is not `multi-prefix`,
	/// so it is a capability this session does not implement.
	@Test("CAP REQ does not ask for a capability advertised under another case")
	func differentlyCasedCapabilityIsNotRequested() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :Multi-Prefix", on: session)

		#expect(capabilityCommands(of: session) == ["END"])
	}

	/// A capability the session does not implement is never requested, however
	/// the server spells it.
	@Test("CAP REQ never asks for a capability the session does not implement")
	func unknownCapabilitiesAreNotRequested() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :example.com/vendor another-unknown", on: session)

		#expect(capabilityCommands(of: session) == ["END"])
	}

	// MARK: - ACK and NAK

	/// capability-negotiation §"The CAP ACK subcommand": an ACK enables the
	/// capabilities it names; a NAK enables nothing. Either way the session
	/// moves on to the next request, and sends `CAP END` when there are none.
	@Test("CAP ACK enables, CAP NAK does not, and CAP END closes negotiation")
	func acknowledgementEnablesAndNegotiationEnds() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :multi-prefix away-notify", on: session)
		try receive(":irc.example.net CAP me ACK :multi-prefix", on: session)

		#expect(session.isCapabilityEnabled(.multiPrefix))

		try receive(":irc.example.net CAP me NAK :away-notify", on: session)

		#expect(session.isCapabilityEnabled(.awayNotify) == false)
		#expect(capabilityCommands(of: session).last == "END")
	}

	/// capability-negotiation: an ACK may carry a `-` prefixed name, which
	/// acknowledges *disabling* that capability.
	@Test("CAP ACK with a leading - disables the capability")
	func negatedAcknowledgementDisables() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :multi-prefix", on: session)
		try receive(":irc.example.net CAP me ACK :multi-prefix", on: session)

		#expect(session.isCapabilityEnabled(.multiPrefix))

		try receive(":irc.example.net CAP me ACK :-multi-prefix", on: session)

		#expect(session.isCapabilityEnabled(.multiPrefix) == false)
		#expect(session.enabledCapabilitiesStringValue.contains("multi-prefix") == false)
	}

	// MARK: - CAP NEW and CAP DEL

	@Test("Removing one alias preserves the bits supplied by another", arguments: [true, false])
	func aliasRemovalProjectsRemainingCapabilities(_ removeStableFirst: Bool) throws {
		let session = session()
		session.enableCapability(.monitorCommand)
		try receive("CAP me ACK :server-time znc.in/server-time-iso", on: session)
		let first = removeStableFirst ? "server-time" : "znc.in/server-time-iso"
		let last = removeStableFirst ? "znc.in/server-time-iso" : "server-time"

		try receive("CAP me DEL :\(first)", on: session)
		#expect(session.isCapabilityEnabled(.serverTime))
		#expect(session.isCapabilityEnabled(.zncServerTimeISO) == removeStableFirst)
		#expect(session.isCapabilityEnabled(.monitorCommand))

		try receive("CAP me ACK :-" + last.replacingOccurrences(of: " ", with: " -"), on: session)
		#expect(session.isCapabilityEnabled(.serverTime) == false)
		#expect(session.isCapabilityEnabled(.zncServerTimeISO) == false)
		#expect(session.isCapabilityEnabled(.monitorCommand))
	}

	@Test("NAK leaves an already enabled capability unchanged")
	func negativeAcknowledgementDoesNotDisableExistingCapability() throws {
		let session = session()
		try receive("CAP me ACK :server-time", on: session)
		try receive("CAP me NAK :-server-time", on: session)
		#expect(session.isCapabilityEnabled(.serverTime))
	}

	@Test(
		"CAP NEW uses dependencies already enabled by an earlier ACK",
		arguments: ["server-time", "znc.in/server-time", "znc.in/server-time-iso"]
	)
	func newCapabilityUsesEnabledDependencies(_ serverTimeName: String) throws {
		var settings = ChatSettings()
		settings.requestChatHistory = true
		let session = TestServerSession(
			configDictionary: [:], nicknamePassword: nil,
			fixture: ChatEnvironmentFixture(settings: settings)
		)
		session.markAsLoggedIn()
		try receive("CAP me ACK :batch message-tags \(serverTimeName)", on: session)
		try receive("CAP me NEW :draft/chathistory", on: session)
		#expect(capabilityCommands(of: session) == ["REQ draft/chathistory"])

		/* Withdrawing the dependency stops the re-offer: `chathistory` itself is
		 withdrawn too so that the request is weighed afresh, not skipped for
		 being outstanding already. */
		try receive("CAP me DEL :message-tags draft/chathistory", on: session)
		session.sentCapabilityCommands.removeAllObjects()
		try receive("CAP me NEW :draft/chathistory", on: session)
		#expect(capabilityCommands(of: session).isEmpty)
	}

	/// capability-negotiation §"The CAP NEW subcommand": after registration a
	/// server may advertise new capabilities, which the session requests the
	/// same way — but without a further `CAP END`, since registration is over.
	@Test("CAP NEW requests the new capability without reopening negotiation")
	func capabilityNewRequestsWithoutEnding() throws {
		let session = session()

		session.markAsLoggedIn()

		try receive(":irc.example.net CAP me NEW :away-notify", on: session)

		#expect(capabilityCommands(of: session) == ["REQ away-notify"])
		#expect(capabilityCommands(of: session).contains("END") == false)
	}

	/// capability-negotiation §"The CAP DEL subcommand": the named capability
	/// stops being available and its effects stop applying at once.
	@Test("CAP DEL disables the capability")
	func capabilityDeleteDisables() throws {
		let session = session()

		try receive(":irc.example.net CAP * LS :away-notify", on: session)
		try receive(":irc.example.net CAP me ACK :away-notify", on: session)

		#expect(session.isCapabilityEnabled(.awayNotify))

		try receive(":irc.example.net CAP me DEL :away-notify", on: session)

		#expect(session.isCapabilityEnabled(.awayNotify) == false)
	}
}
