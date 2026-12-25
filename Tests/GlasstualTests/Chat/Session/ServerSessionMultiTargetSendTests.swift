// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** Sending one message to several channels — `/amsg`, and the multi-selection
 the server list allows — groups the targets onto one command only when the
 server said it would accept several. Almost no server advertises `TARGMAX` for
 `PRIVMSG`, so the ungrouped path is the one nearly every user gets, and the
 grouped tests in `IRCSpecBatchTests` all set `TARGMAX` first. */
@MainActor
@Suite("Multi-target text sending")
struct ServerSessionMultiTargetSendTests {
	@Test("A queued slash command retains its original channel after selection changes")
	func queuedSlashCommandKeepsTarget() async throws {
		let session = session()
		session.markAsLoggedIn()
		let targets = try channels(["#one", "#two"], on: session)
		session.recordedOutput.selectedSession = session
		session.recordedOutput.selectedConversation = targets[0]
		let admission = RenderAdmission(capacity: 1)
		session.renderAdmission = admission
		session.outboundTextProducer = Self.waitingProducer(admission)
		let ticket = admission.submit(for: "existing")
		defer { session.cancelPendingSessionTasks(); admission.finish(ticket) }
		session.inputText("/me hello", destination: targets[0])
		#expect(session.sentLines.count == 0)
		session.recordedOutput.selectedConversation = targets[1]
		admission.finish(ticket)
		await drainProducer(on: session)
		#expect(session.sentLines as? [String] == ["PRIVMSG #one :\u{1}ACTION hello\u{1}"])
	}

	@Test("A queued console command cannot adopt a newly selected channel")
	func queuedConsoleCommandKeepsNoTarget() async throws {
		let session = session()
		session.markAsLoggedIn()
		let channel = try #require(channels(["#one"], on: session).first)
		session.recordedOutput.selectedSession = session
		session.recordedOutput.selectedConversation = nil
		let admission = RenderAdmission(capacity: 1)
		session.renderAdmission = admission
		session.outboundTextProducer = Self.waitingProducer(admission)
		let ticket = admission.submit(for: "existing")
		defer { session.cancelPendingSessionTasks(); admission.finish(ticket) }
		session.inputText("/part", destination: session)
		#expect(session.sentLines.count == 0)
		session.recordedOutput.selectedConversation = channel
		admission.finish(ticket)
		await drainProducer(on: session)
		#expect(session.sentLines.count == 0)
	}

	/// A producer that waits for capacity before every step, as the later lines
	/// of a long paste do, so the tests below reach what happens after a wait.
	static func waitingProducer(_ admission: RenderAdmission) -> OutboundTextProducer {
		OutboundTextProducer(admission: admission, idleAdmissionSteps: 0)
	}

	private func drainProducer(on session: ServerSession) async {
		let deadline = ContinuousClock.now + .seconds(5)
		while session.outboundTextProducer?.pendingProducerCount != 0, ContinuousClock.now < deadline {
			await Task.yield()
		}
		#expect(session.outboundTextProducer?.pendingProducerCount == 0)
	}

	@Test("An approved large paste waits for transcript capacity and keeps later input behind it", .timeLimit(.minutes(1)))
	func largePasteHasBoundedOrderedAdmission() async throws {
		let session = session()
		let channel = try #require(channels(["#one"], on: session).first)
		let admission = RenderAdmission(capacity: 2)
		session.renderAdmission = admission
		session.outboundTextProducer = Self.waitingProducer(admission)
		let initial = [admission.submit(for: "existing"), admission.submit(for: "existing")]
		var tickets: [UUID] = []
		let (printed, continuation) = AsyncStream<String>.makeStream()
		defer { session.cancelPendingSessionTasks(); continuation.finish() }
		session.linePrintObserver = { request in
			tickets.append(admission.submit(for: channel.uniqueIdentifier))
			continuation.yield(request.messageBody)
		}
		let expected = (0 ..< 80).map { "line-\($0)" }
		session.inputText(expected.joined(separator: "\n"), destination: channel)
		let confirmation = try #require(session.scheduled.confirmations.values.first)
		await confirmation.value
		#expect(session.sentLines.count == 0)
		#expect(session.outboundTextProducer?.pendingProducerCount == 1)
		session.inputText("after", destination: channel)
		#expect(session.outboundTextProducer?.pendingProducerCount == 2)
		for ticket in initial {
			admission.finish(ticket)
		}
		var iterator = printed.makeAsyncIterator()
		for body in expected + ["after"] {
			#expect(await iterator.next() == body)
			#expect(admission.pendingCount <= 2)
			let ticket = try #require(tickets.first)
			tickets.removeFirst()
			admission.finish(ticket)
		}
		#expect(session.sentLines.compactMap { $0 as? String } == (expected + ["after"]).map { "PRIVMSG #one :\($0)" })
	}

	private nonisolated enum DestinationChange: CaseIterable {
		case removed, renamed, reconnected
	}

	@Test("A queued text producer rejects a changed target or IRC session", arguments: DestinationChange.allCases)
	private func queuedTextValidatesDestination(change: DestinationChange) async throws {
		let session = session()
		let channel = try #require(session.findConversationOrCreate("alice", isDirect: true))
		channel.activate()
		let admission = RenderAdmission(capacity: 1)
		session.renderAdmission = admission
		session.outboundTextProducer = Self.waitingProducer(admission)
		let ticket = admission.submit(for: "existing")
		defer { session.cancelPendingSessionTasks(); admission.finish(ticket) }
		session.sendText(NSAttributedString(string: "must not cross the boundary"), as: .privmsg, to: channel)
		#expect(session.sentLines.count == 0)
		switch change {
		case .reconnected:
			session.startup = StartupState()
		case .removed:
			session.conversationList.removeAll { $0 === channel }
		case .renamed:
			channel.name = "bob"
			try #require(channel.name == "bob")
		}
		admission.finish(ticket)
		let deadline = ContinuousClock.now + .seconds(5)
		while session.outboundTextProducer?.pendingProducerCount != 0, ContinuousClock.now < deadline {
			await Task.yield()
		}
		#expect(session.outboundTextProducer?.pendingProducerCount == 0)
		#expect(session.sentLines.count == 0)
	}

	private func session() -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.identity.hostmask = "me!user@example.org"

		return session
	}

	private func channels(_ names: [String], on session: TestServerSession) throws -> [Conversation] {
		try names.map { name in
			let channel = try #require(session.findConversationOrCreate(name))
			channel.activate()

			return channel
		}
	}

	@Test("A server that advertises no TARGMAX gets one command per channel")
	func withoutTargmaxEachChannelGetsItsOwnLine() throws {
		let session = session()
		let targets = try channels(["#one", "#two", "#three"], on: session)

		/* Zero is what "the server said nothing" reads as, and nothing is what
		 a session may not build a comma-separated target list on. */
		#expect(session.supportInfo.maximumTargets(forCommand: "PRIVMSG") == 0)
		#expect(session.supportInfo.groupsMultipleTargets(forCommand: "PRIVMSG") == false)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(
			session.sentLines.compactMap { $0 as? String } == [
				"PRIVMSG #one :hello",
				"PRIVMSG #two :hello",
				"PRIVMSG #three :hello",
			]
		)
	}

	/// `TARGMAX=PRIVMSG:1` says outright that one target is the most it takes,
	/// which has to read the same way as advertising nothing at all.
	@Test("A TARGMAX of one is the same as no TARGMAX")
	func aTargmaxOfOneIsUngrouped() throws {
		let session = session()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:1")
		let targets = try channels(["#one", "#two"], on: session)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(
			session.sentLines.compactMap { $0 as? String } == [
				"PRIVMSG #one :hello",
				"PRIVMSG #two :hello",
			]
		)
	}

	/// `TARGMAX=PRIVMSG:`, the command named with an empty value, is how a
	/// server says it imposes no limit for that command.
	@Test("An empty TARGMAX value sends one command for all channels")
	func emptyTargmaxValueGroupsEveryChannel() throws {
		let session = session()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:")
		let targets = try channels(["#one", "#two"], on: session)

		#expect(session.supportInfo.maximumTargets(forCommand: "PRIVMSG") == 0)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(session.sentLines.compactMap { $0 as? String } == ["PRIVMSG #one,#two :hello"])
	}

	@Test("An unlimited target list is still split where the line has no room for it")
	func unlimitedTargetsAreSplitByBytes() throws {
		let session = session()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:")
		let names = (0 ..< 12).map { "#" + String(repeating: "c", count: 40) + "\($0)" }
		let targets = try channels(names, on: session)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		let lines = session.sentLines.compactMap { $0 as? String }
		let lists = lines.map { $0.split(separator: " ")[1] }
		#expect(lines.count > 1)
		#expect(lines.allSatisfy { $0.hasSuffix(" :hello") && $0.utf8.count <= ProtocolLimits.maximumBodyLength / 2 + 20 })
		#expect(lists.flatMap { $0.split(separator: ",").map(String.init) } == names)
	}

	/** A limit the server did advertise is used to the letter: the channels go
	 out in comma-separated groups of that size, in order, and the remainder
	 rides the last line. */
	@Test("A TARGMAX above one groups the channels into lines that size")
	func aTargmaxAboveOneGroupsChannels() throws {
		let session = session()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:2")
		let targets = try channels(["#one", "#two", "#three", "#four", "#five"], on: session)

		#expect(session.supportInfo.groupsMultipleTargets(forCommand: "PRIVMSG"))

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(
			session.sentLines.compactMap { $0 as? String } == [
				"PRIVMSG #one,#two :hello",
				"PRIVMSG #three,#four :hello",
				"PRIVMSG #five :hello",
			]
		)
	}

	private func labelledSession() -> TestServerSession {
		let session = session()
		session.setConnectionTransportForTesting(.connected)
		session.userNickname = "me"
		session.markAsLoggedIn()
		session.enableCapability([.messageTags, .echoMessage, .batch, .labeledResponse])
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:4")
		return session
	}

	@Test("While messages are labelled every channel gets its own line and its own echo")
	func labelledChannelsAreTrackedSeparately() throws {
		let session = labelledSession()
		defer { session.failPendingDeliveriesForDisconnect() }
		let names = ["#one", "#two", "#three"]
		let targets = try channels(names, on: session)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		let labels = session.sentLines.compactMap { ($0 as? String).flatMap(LabeledResponsePolicy.label(inOutgoingLine:)) }
		#expect(Set(labels).count == 3)
		#expect(session.sentLines.compactMap { $0 as? String } == zip(labels, names).map { "@label=\($0) PRIVMSG \($1) :hello" })
		#expect(session.printedLines.count == 3)

		/* One refusal fails the line of that channel only. */
		let failure = try #require(Message(line: "@label=\(labels[1]) :irc 404 me #two :Cannot send to channel", on: session))
		_ = session.resolveLabeledResponse(for: failure)
		#expect(labels.map(session.deliveryState(forLabel:)) == [.pending, .none, .pending])

		let echo = try #require(Message(line: "@label=\(labels[2]);msgid=m3 :me!u@h PRIVMSG #three :hello", on: session))
		#expect(session.resolveLabeledResponse(for: echo))
		#expect(labels.map(session.deliveryState(forLabel:)) == [.pending, .none, .none])
	}

	@Test("A labelled /msg reaches each channel once, however it is spelled")
	func labelledMsgReachesEachChannelOnce() throws {
		let session = labelledSession()
		defer { session.failPendingDeliveriesForDisconnect() }
		_ = try channels(["#one", "#two"], on: session)

		session.sendCommand("msg #ONE,#two,#One hello", completeTarget: false, target: nil)

		let lines = session.sentLines.compactMap { $0 as? String }
		#expect(lines.map { $0.drop { $0 != " " } } == [" PRIVMSG #ONE :hello", " PRIVMSG #two :hello"])
	}

	@Test("With echo-message and no labels the channels share a line and wait for its echoes")
	func groupedLineWaitsForItsEchoes() throws {
		let session = session()
		session.enableCapability(.echoMessage)
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:4")
		let targets = try channels(["#one", "#two"], on: session)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(session.sentLines.compactMap { $0 as? String } == ["PRIVMSG #one,#two :hello"])
		#expect(session.printedLines.count == 0)
	}

	/// A destination is matched to its channel under the server's casemapping,
	/// so a spelling that differs from the channel's own is still the channel
	/// the grouped line already reached.
	@Test("A /msg destination spelled differently from its channel is sent once")
	func msgDestinationMatchedByCasemappingIsSentOnce() throws {
		let session = session()
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:4")
		_ = try channels(["#one", "#two"], on: session)

		session.sendCommand("msg #ONE,#two,#One hello", completeTarget: false, target: nil)

		#expect(session.sentLines.compactMap { $0 as? String } == ["PRIVMSG #one,#two :hello"])
	}

	/// The channels the session is in are grouped; a destination that is not
	/// one of them still gets its own line.
	@Test("A /msg to grouped channels and another target sends both")
	func msgGroupsChannelsAndSendsTheRestSeparately() throws {
		let session = session()
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:4")
		_ = try channels(["#one", "#two"], on: session)

		session.sendCommand("msg #ONE,#two,#other hello", completeTarget: false, target: nil)

		#expect(session.sentLines.compactMap { $0 as? String } == [
			"PRIVMSG #one,#two :hello",
			"PRIVMSG #other :hello",
		])
	}

	/// `MAXTARGETS` is the older, command-agnostic form of the same statement,
	/// and it groups the same way for a command `TARGMAX` did not name.
	@Test("MAXTARGETS groups the channels where TARGMAX named no command")
	func maximumTargetsGroupsChannels() throws {
		let session = session()
		session.supportInfo.processConfigurationData("MAXTARGETS=3")
		let targets = try channels(["#one", "#two", "#three", "#four"], on: session)

		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: targets)

		#expect(
			session.sentLines.compactMap { $0 as? String } == [
				"PRIVMSG #one,#two,#three :hello",
				"PRIVMSG #four :hello",
			]
		)
	}

	/// A query is not a channel, so it is sent on its own even where the server
	/// would take several targets on one command.
	@Test("A private message is never grouped with a channel")
	func queriesAreSentOnTheirOwn() throws {
		let session = session()
		session.supportInfo.processConfigurationData("TARGMAX=PRIVMSG:4")

		let channel = try #require(session.findConversationOrCreate("#one"))
		let query = try #require(session.findConversationOrCreate("alice", isDirect: true))
		let second = try #require(session.findConversationOrCreate("#two"))
		channel.activate()
		query.activate()
		second.activate()

		session.sendText(
			NSAttributedString(string: "hello"),
			as: .privmsg,
			toConversations: [channel, query, second]
		)

		#expect(
			session.sentLines.compactMap { $0 as? String } == [
				"PRIVMSG alice :hello",
				"PRIVMSG #one,#two :hello",
			]
		)
	}

	@Test("Nothing is sent for an empty message or an empty target list")
	func emptyInputSendsNothing() throws {
		let session = session()
		let targets = try channels(["#one"], on: session)

		session.sendText(NSAttributedString(string: ""), as: .privmsg, toConversations: targets)
		session.sendText(NSAttributedString(string: "hello"), as: .privmsg, toConversations: [])

		#expect(session.sentLines.count == 0)
	}
}
