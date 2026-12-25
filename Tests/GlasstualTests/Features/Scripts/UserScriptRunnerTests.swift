// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("User script runner")
@MainActor
struct UserScriptRunnerTests {
	private static let subroutineNameKeyword = AEKeyword(0x736E_616D)

	@Test("Script results are discarded as soon as application shutdown begins")
	func applicationShutdownDiscardsOutput() {
		let session = TestServerSession()
		session.setConnectionTransportForTesting(.connected)
		let invocation = ScriptInvocation(session: session, target: nil)
		#expect(session.scriptInvocationIsCurrent(invocation))
		session.fixture.applicationState.applicationIsTerminating = true

		session.sendGlasstualCmdScriptResult("/raw PRIVMSG #scripts :late result", to: invocation)

		#expect(session.scriptInvocationIsCurrent(invocation) == false)
		#expect(session.sentLines.count == 0)
	}

	@Test("Delayed script output cannot target a replacement connection or channel")
	func staleScriptDestination() throws {
		let session = TestServerSession()
		session.setConnectionTransportForTesting(.connected)
		let channel = try #require(session.findConversationOrCreate("#scripts"))
		let original = ScriptInvocation(session: session, target: channel.name)
		#expect(session.scriptInvocationIsCurrent(original))
		session.cancelPendingSessionTasks()
		session.sendGlasstualCmdScriptResult("/raw PRIVMSG #scripts :old session", to: original)
		#expect(session.sentLines.count == 0)
		let removedChannel = ScriptInvocation(session: session, target: channel.name)
		session.conversationList = []
		_ = try #require(session.findConversationOrCreate("#scripts"))
		session.sendGlasstualCmdScriptResult("/raw PRIVMSG #scripts :old channel", to: removedChannel)
		#expect(session.sentLines.count == 0)
		let current = ScriptInvocation(session: session, target: "#scripts")
		session.sendGlasstualCmdScriptResult("/raw PRIVMSG #scripts :current", to: current)
		#expect(session.sentLines as? [String] == ["PRIVMSG #scripts :current"])
	}

	@Test("The Apple event carries the requested handler name")
	func appleEventCarriesHandlerName() throws {
		let handler = UserScriptRunner.handlerName
		let event = UserScriptRunner.appleEvent(handler: handler, input: "in", target: "#channel")
		let name = try #require(event.paramDescriptor(forKeyword: Self.subroutineNameKeyword)?.stringValue)
		#expect(name == handler)
	}

	@Test("The Apple event passes input and destination as the direct object list")
	func appleEventCarriesArguments() throws {
		let event = UserScriptRunner.appleEvent(
			handler: UserScriptRunner.handlerName,
			input: "hello",
			target: "#glasstual"
		)
		let arguments = try #require(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
		#expect(arguments.numberOfItems == 2)
		#expect(arguments.atIndex(1)?.stringValue == "hello")
		#expect(arguments.atIndex(2)?.stringValue == "#glasstual")
	}

	@Test("A nil destination is passed as an empty string")
	func appleEventUsesEmptyStringForMissingTarget() throws {
		let event = UserScriptRunner.appleEvent(
			handler: UserScriptRunner.handlerName,
			input: "",
			target: nil
		)
		let arguments = try #require(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
		#expect(arguments.atIndex(2)?.stringValue == "")
	}

	@Test("An operation that never ends is given up on at the limit", .timeLimit(.minutes(1)))
	func overrunningOperationTimesOut() async {
		let (blocker, continuation) = AsyncStream<Void>.makeStream()
		defer { continuation.finish() }

		await #expect(throws: UserScriptRunner.OutputError.timedOut) {
			try await UserScriptRunner.firstResult(within: .milliseconds(50)) {
				// The operation ignores cancellation, as a running script does.
				await Task.detached { for await _ in blocker {} }.value
			}
		}
	}

	@Test("An operation inside the limit gives its value or its own error")
	func promptOperationKeepsItsResult() async throws {
		#expect(try await UserScriptRunner.firstResult { "done" } == "done")
		await #expect(throws: UserScriptRunner.OutputError.tooLarge) {
			try await UserScriptRunner.firstResult { throw UserScriptRunner.OutputError.tooLarge }
		}
	}

	@Test("Cancelling the caller ends the wait without the operation", .timeLimit(.minutes(1)))
	func cancellationEndsTheWait() async {
		let (blocker, blockerContinuation) = AsyncStream<Void>.makeStream()
		let (started, startedContinuation) = AsyncStream<Void>.makeStream()
		defer { blockerContinuation.finish() }
		let waiting = Task {
			try await UserScriptRunner.firstResult(within: .seconds(3600)) {
				startedContinuation.finish()
				await Task.detached { for await _ in blocker {} }.value
			}
		}
		for await _ in started {}

		waiting.cancel()

		await #expect(throws: CancellationError.self) { try await waiting.value }
	}

	/// Writes `data` and closes the handle. Blocking on purpose: a
	/// pipe holds about 64 KB, so this returns only once something else has
	/// drained what it wrote.
	@concurrent
	private static func write(_ data: Data, to handle: FileHandle) async throws {
		defer { try? handle.close() }
		try handle.write(contentsOf: data)
	}

	/// Reading only after a script has terminated would deadlock one that writes
	/// more than the pipe holds: it blocks in `write(2)` and never exits.
	@Test("Output larger than the pipe buffer is drained while the script still runs")
	func outputLargerThanThePipeBufferIsDrained() async throws {
		let pipe = Pipe()
		let byteCount = 512 * 1024
		let expected = Data((0 ..< byteCount).map { UInt8(truncatingIfNeeded: $0) })
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading) }

		try await Self.write(expected, to: pipe.fileHandleForWriting)

		let data = try await output.value
		try? pipe.fileHandleForReading.close()

		#expect(data == expected)
	}

	/// Silent pipes must not delay another reader. A regression leaves the
	/// completed reader waiting on them, and the time limit ends the test.
	@Test("Silent script readers do not block independent output", .timeLimit(.minutes(1)))
	func idleReadersLeaveThePoolFree() async throws {
		let idlePipes = (0 ..< 64).map { _ in Pipe() }
		defer {
			for idle in idlePipes {
				try? idle.fileHandleForWriting.close()
				try? idle.fileHandleForReading.close()
			}
		}

		try await withThrowingTaskGroup(of: Data.self) { group in
			for idle in idlePipes {
				group.addTask { try await UserScriptRunner.readOutput(from: idle.fileHandleForReading) }
			}

			let pipe = Pipe()
			let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading) }
			try await Self.write(Data(repeating: 0x41, count: 16), to: pipe.fileHandleForWriting)

			#expect(try await output.value.count == 16)
			try? pipe.fileHandleForReading.close()

			for idle in idlePipes {
				try? idle.fileHandleForWriting.close()
			}
			for try await data in group {
				#expect(data.isEmpty)
			}
		}
	}

	@Test("Cancelling an idle reader completes without waiting for its writer", .timeLimit(.minutes(1)))
	func cancellationStopsIdleRead() async {
		let pipe = Pipe()
		defer {
			try? pipe.fileHandleForReading.close()
			try? pipe.fileHandleForWriting.close()
		}
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading) }
		// Cancellation before the reader starts only tests its initial guard.
		// Wait for the native readiness bridge so the suspended stream and its
		// handler teardown are both exercised, with a deadline for regressions.
		let deadline = ContinuousClock.now.advanced(by: .seconds(5))
		while pipe.fileHandleForReading.readabilityHandler == nil,
		      ContinuousClock.now < deadline, !Task.isCancelled
		{
			await Task.yield()
		}
		#expect(pipe.fileHandleForReading.readabilityHandler != nil)
		output.cancel()
		await #expect(throws: CancellationError.self) { try await output.value }
		#expect(pipe.fileHandleForReading.readabilityHandler == nil)
	}

	@Test("A stop request returns what was read while a background child still holds the pipe", .timeLimit(.minutes(1)))
	func stopReturnsOutputReadSoFar() async throws {
		let pipe = Pipe()
		defer {
			try? pipe.fileHandleForReading.close()
			try? pipe.fileHandleForWriting.close()
		}
		let (stop, continuation) = AsyncStream<Void>.makeStream()
		try pipe.fileHandleForWriting.write(contentsOf: Data("done\n".utf8))
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading, stop: stop) }

		// The write end stays open, as a child the script left running would keep it.
		let deadline = ContinuousClock.now.advanced(by: .seconds(5))
		while pipe.fileHandleForReading.readabilityHandler == nil, ContinuousClock.now < deadline {
			await Task.yield()
		}
		continuation.yield(())

		#expect(try await output.value == Data("done\n".utf8))
	}

	@Test("The drain gives up on a held pipe after the grace period and keeps the partial output", .timeLimit(.minutes(1)))
	func drainEndsAtTheGracePeriod() async throws {
		let pipe = Pipe()
		defer {
			try? pipe.fileHandleForReading.close()
			try? pipe.fileHandleForWriting.close()
		}
		try pipe.fileHandleForWriting.write(contentsOf: Data("partial".utf8))
		let (stop, continuation) = AsyncStream<Void>.makeStream()
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading, stop: stop) }

		let result = await UserScriptRunner.drained(output, stop: continuation, grace: .milliseconds(100))

		#expect(try result.get() == Data("partial".utf8))
	}

	@Test("Cancelling the drain stops the reader instead of waiting for end of file", .timeLimit(.minutes(1)))
	func cancellingTheDrainStopsTheReader() async {
		let pipe = Pipe()
		defer {
			try? pipe.fileHandleForReading.close()
			try? pipe.fileHandleForWriting.close()
		}
		let (stop, continuation) = AsyncStream<Void>.makeStream()
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading, stop: stop) }
		let drain = Task { await UserScriptRunner.drained(output, stop: continuation, grace: .seconds(3600)) }
		let deadline = ContinuousClock.now.advanced(by: .seconds(5))
		while pipe.fileHandleForReading.readabilityHandler == nil, ContinuousClock.now < deadline {
			await Task.yield()
		}

		drain.cancel()
		let result = await drain.value

		#expect(throws: CancellationError.self) { try result.get() }
	}

	@Test("Oversized output is drained but rejected, never returned as partial commands")
	func outputPastTheCeilingIsRejected() async throws {
		let pipe = Pipe()
		let byteCount = UserScriptRunner.maximumOutputBytes + (128 * 1024)
		let output = Task { try await UserScriptRunner.readOutput(from: pipe.fileHandleForReading) }

		try await Self.write(Data(repeating: 0x41, count: byteCount), to: pipe.fileHandleForWriting)

		let result = await output.result
		try? pipe.fileHandleForReading.close()

		#expect(throws: UserScriptRunner.OutputError.tooLarge) { try result.get() }
	}

	@Test("Invalid UTF-8 is an error, including a valid command followed by a truncated scalar")
	func invalidEncodingRejectsTheWholeOutput() {
		let data = Data("/join #must-not-run\n".utf8) + Data([0xF0, 0x9F])
		#expect(throws: UserScriptRunner.OutputError.invalidUTF8) {
			try UserScriptRunner.decodedOutput(data)
		}
	}

	@Test("Empty output and exactly the output ceiling remain valid")
	func validOutputBoundaries() throws {
		#expect(try UserScriptRunner.decodedOutput(Data()) == "")
		let data = Data(repeating: 0x41, count: UserScriptRunner.maximumOutputBytes)
		#expect(try UserScriptRunner.decodedOutput(data).utf8.count == data.count)
	}

	@Test("A valid write-only pipe handle is rejected before installing a reader")
	func outputReadFailureIsReported() async throws {
		let pipe = Pipe()
		defer {
			try? pipe.fileHandleForReading.close()
			try? pipe.fileHandleForWriting.close()
		}
		await #expect(throws: POSIXError(.EBADF)) {
			try await UserScriptRunner.readOutput(from: pipe.fileHandleForWriting)
		}
	}
}
