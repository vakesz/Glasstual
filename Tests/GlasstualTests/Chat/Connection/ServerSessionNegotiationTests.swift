// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Server session capability negotiation")
struct ServerSessionNegotiationTests {
	@Test("Grouped requests fit the wire budget and preserve order")
	func groupedRequestsRespectByteLimit() {
		let names = (0 ..< 80).map { "vendor/capability-\($0)" }
		let groups = CapabilityRequestBatching.groups(names)
		#expect(groups.count > 1)
		#expect(groups.flatMap(\.self) == names)
		#expect(groups.allSatisfy { "CAP REQ :\($0.joined(separator: " "))\r\n".utf8.count <= 512 })
	}

	@Test("Disabling SASL skips negotiation while retaining the password for NickServ")
	func disabledSASLKeepsPassword() throws {
		let session = makeSession(configuration: ["usesSASL": false], nicknamePassword: "secret")
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN,SCRAM-SHA-256,EXTERNAL",
			on: session
		))
		#expect(capabilityCommands(of: session) == ["END"])
		#expect(session.sasl.exchange?.mechanism == nil)
		#expect(session.config.pendingNicknamePassword == .set("secret"))
		// Nothing was asked of the server, so no SASL deadline runs.
		#expect(session.sasl.isDeadlineRunning == false)
	}

	@Test("A standard reply is printed to the channel it names, or to the console")
	func standardRepliesArePrintedToConsoleOrChannel() throws {
		let session = TestServerSession()

		try session.receiveStandardReply(message(
			":irc.example.net FAIL BOX BOXES_INVALID STACK CLOCKWISE :Given boxes are not supported",
			on: session
		))

		#expect(session.printedLines.count == 1)
		try expectPrintedLine(
			at: 0,
			on: session,
			body: "FAIL BOX/BOXES_INVALID: Given boxes are not supported",
			type: .debug,
			channel: nil
		)

		try session.receiveStandardReply(message(
			":irc.example.net NOTE * OPER_MESSAGE :The message",
			on: session
		))
		try expectPrintedLine(
			at: 1,
			on: session,
			body: "NOTE */OPER_MESSAGE: The message",
			type: .notice,
			channel: nil
		)

		let channel = try #require(session.findConversationOrCreate("#chat"))
		try session.receiveStandardReply(message(
			":irc.example.net WARN REHASH CERTS_EXPIRED #chat :Certificate has expired",
			on: session
		))
		try expectPrintedLine(
			at: 2,
			on: session,
			body: "WARN REHASH/CERTS_EXPIRED: Certificate has expired",
			type: .notice,
			channel: channel
		)

		try session.receiveStandardReply(message(
			":irc.example.net WARN REHASH CERTS_EXPIRED #other :Certificate has expired",
			on: session
		))

		let unmatched = try #require(printedLine(at: 3, on: session))

		#expect(unmatched["channel"] == nil)
	}

	/// A `CAP REQ` line is granted or refused whole. Refusing a line of several
	/// names says nothing about which one was the problem.
	@Test("A refused group of capabilities is asked for again one name at a time")
	func refusedGroupIsRequestedIndividually() throws {
		let session = TestServerSession()

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :multi-prefix server-time",
			on: session
		))
		#expect(capabilityCommands(of: session) == ["REQ multi-prefix server-time"])

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP me NAK :multi-prefix server-time",
			on: session
		))

		#expect(capabilityCommands(of: session).dropFirst() == ["REQ multi-prefix", "REQ server-time"])

		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP me ACK :multi-prefix", on: session))
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP me NAK :server-time", on: session))

		#expect(session.isCapabilityEnabled(.multiPrefix))
		#expect(session.isCapabilityEnabled(.serverTime) == false)
		#expect(capabilityCommands(of: session).last == "END")
		#expect(capabilityCommands(of: session).filter { $0.hasPrefix("REQ") }.count == 3)
	}

	private func makeSession(configuration: NSDictionary, nicknamePassword: String) -> TestServerSession {
		guard let configuration = configuration as? [String: Any] else {
			preconditionFailure("Test configuration must bridge to a Swift dictionary")
		}

		return TestServerSession(
			configDictionary: configuration,
			nicknamePassword: nicknamePassword
		)
	}

	private func message(_ line: String, on session: ServerSession) throws -> Message {
		try #require(Message(line: line, on: session))
	}

	private func capabilityCommands(of session: TestServerSession) -> [String] {
		(session.sentCapabilityCommands as NSArray).compactMap { $0 as? String }
	}

	private func printedLine(at index: Int, on session: TestServerSession) -> [String: Any]? {
		session.printedLines[index] as? [String: Any]
	}

	private func expectPrintedLine(
		at index: Int,
		on session: TestServerSession,
		body: String,
		type: ChatLineKind,
		channel: Conversation?,
		sourceLocation: SourceLocation = #_sourceLocation
	) throws {
		let printed = try #require(printedLine(at: index, on: session), sourceLocation: sourceLocation)

		#expect(printed["messageBody"] as? String == body, sourceLocation: sourceLocation)
		#expect((printed["lineType"] as? NSNumber)?.uintValue == type.rawValue, sourceLocation: sourceLocation)
		#expect(printed["channel"] as? Conversation === channel, sourceLocation: sourceLocation)
	}
}
