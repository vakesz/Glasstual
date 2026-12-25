// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
private final class CompletionWindow: InputCompletionWindow {
	var inputTextField: InputField!
	var selectedSession: ServerSession?
	var selectedConversation: Conversation?
}

@MainActor
@Suite("Input completion", .serialized)
struct InputCompletionTests {
	private static let completionSuffixKey = SettingsKeys.Input.tabCompletionSuffix.name

	/// The tests run against the scheme's scratch defaults suite, so whatever
	/// the key held is put back rather than left behind.
	private func withSetting(_ key: String, setTo value: Any, _ body: () throws -> Void) rethrows {
		let defaults = GlasstualUserDefaults.container
		let original = defaults.persistedObject(forKey: key)
		defer {
			if let original {
				defaults.set(original, forKey: key)
			} else {
				defaults.removeObject(forKey: key)
			}
		}

		defaults.set(value, forKey: key)

		try body()
	}

	/// The completion reads the field's window, so the host outlives the field.
	private func hostWindow() -> NSWindow {
		NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
	}

	private func makeTextField(in host: NSWindow) -> InputField {
		let textField = InputField(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
		host.contentView?.addSubview(textField)

		return textField
	}

	private func makeChannel(on session: ServerSession, nicknames: [String]) -> Conversation {
		let channel = Conversation(config: ConversationConfig(name: "#chat"))
		channel.associatedSession = session
		channel.activate()
		for nickname in nicknames {
			channel.addUser(session.findUserOrCreate(nickname))
		}
		return channel
	}

	@Test("Completing a local command keeps the command prefix and adds a space")
	func completionCompletesLocalCommandAndPreservesCommandPrefix() {
		let host = hostWindow()
		let textField = makeTextField(in: host)
		let window = CompletionWindow()
		window.inputTextField = textField
		textField.stringValue = "/jo"
		textField.setSelectedRange(NSRange(location: 3, length: 0))

		let completion = InputCompletion(window: window)

		completion.complete(movingForward: true)
		#expect(textField.string == "/join ")
		#expect(textField.selectedRange.location == 6)
	}

	@Test("Completing a nickname draws on the channel members and the configured suffix")
	func completionUsesChannelMembersAndConfiguredSuffix() {
		withSetting(Self.completionSuffixKey, setTo: ": ") {
			let session = TestServerSession()
			let channel = makeChannel(on: session, nicknames: ["Alice"])

			let host = hostWindow()
			let textField = makeTextField(in: host)
			let window = CompletionWindow()
			window.selectedSession = session
			window.selectedConversation = channel
			window.inputTextField = textField
			textField.stringValue = "Al"
			textField.setSelectedRange(NSRange(location: 2, length: 0))

			let completion = InputCompletion(window: window)

			completion.complete(movingForward: true)
			#expect(textField.string == "Alice: ")
		}
	}

	@Test("Repeated completion cycles through one coherent session in both directions")
	func completionCyclesThroughCandidates() {
		withSetting(Self.completionSuffixKey, setTo: ": ") {
			let session = TestServerSession()
			let channel = makeChannel(on: session, nicknames: ["Bob", "Alice"])

			let host = hostWindow()
			let textField = makeTextField(in: host)
			let window = CompletionWindow()
			window.selectedSession = session
			window.selectedConversation = channel
			window.inputTextField = textField
			textField.setSelectedRange(NSRange(location: 0, length: 0))

			let completion = InputCompletion(window: window)

			completion.complete(movingForward: true)
			#expect(textField.string == "Alice: ")

			completion.complete(movingForward: true)
			#expect(textField.string == "Bob: ")

			completion.complete(movingForward: false)
			#expect(textField.string == "Alice: ")
		}
	}

	@Test("Joins and parts between two presses of Tab do not change the cycle")
	func membershipChangesDoNotReorderTheCycle() {
		withSetting(Self.completionSuffixKey, setTo: ": ") {
			let session = TestServerSession()
			let channel = makeChannel(on: session, nicknames: ["Alice", "Bob", "Carol"])

			let host = hostWindow()
			let textField = makeTextField(in: host)
			let window = CompletionWindow()
			window.selectedSession = session
			window.selectedConversation = channel
			window.inputTextField = textField

			let completion = InputCompletion(window: window)

			completion.complete(movingForward: true)
			#expect(textField.string == "Alice: ")

			channel.addUser(session.findUserOrCreate("Aaron"))
			channel.removeMember(withNickname: "Alice")

			completion.complete(movingForward: true)
			#expect(textField.string == "Bob: ")
			completion.complete(movingForward: true)
			#expect(textField.string == "Carol: ")
			completion.complete(movingForward: true)
			#expect(textField.string == "Alice: ")
		}
	}

	@Test("A service that is a member of the channel is offered once")
	func aServiceInTheChannelIsOfferedOnce() {
		withSetting(Self.completionSuffixKey, setTo: ": ") {
			let session = TestServerSession()
			let channel = makeChannel(on: session, nicknames: ["NickServ", "Nicole"])

			let host = hostWindow()
			let textField = makeTextField(in: host)
			let window = CompletionWindow()
			window.selectedSession = session
			window.selectedConversation = channel
			window.inputTextField = textField
			textField.stringValue = "ni"
			textField.setSelectedRange(NSRange(location: 2, length: 0))

			let completion = InputCompletion(window: window)
			var offered: [String] = []
			for _ in 0 ..< 3 {
				completion.complete(movingForward: true)
				offered.append(textField.string)
			}

			#expect(Set(offered.prefix(2)) == ["NickServ: ", "Nicole: "])
			#expect(offered[2] == offered[0])
		}
	}

	@Test("Production completion over a large attached member list never publishes weight decay")
	func largeMemberListCompletionDoesNotPublish() {
		let session = TestServerSession()
		let channel = Conversation(config: ConversationConfig(name: "#completion"))
		channel.associatedSession = session
		channel.activate()
		let memberList = MemberList()
		memberList.assign(to: channel)
		let beforeNames = memberList.presentationRevision
		channel.withMemberPresentationUpdates {
			for index in 0 ..< 2048 {
				channel.addUser(session.findUserOrCreate(String(format: "member%04d", index)))
			}
			channel.addUser(session.findUserOrCreate("_memberTrimmed"))
		}
		#expect(memberList.presentationRevision == beforeNames + 1)
		let publicationCount = memberList.presentationRevision
		channel.recordConversation(with: "member2047", direction: .incoming)
		channel.recordConversation(with: "member2046", direction: .outgoing)
		let cache = TranscriptMemberDirectoryCache()
		let snapshot = cache.members(in: channel)

		let host = hostWindow()
		let textField = makeTextField(in: host)
		let window = CompletionWindow()
		window.inputTextField = textField
		window.selectedSession = session
		window.selectedConversation = channel
		let completion = InputCompletion(window: window)
		textField.stringValue = "say @member"
		textField.setSelectedRange(NSRange(location: textField.string.utf16.count, length: 0))
		completion.complete(movingForward: true)
		#expect(textField.string == "say @member2047 ")
		completion.complete(movingForward: true)
		#expect(textField.string == "say @member2046 ")
		completion.complete(movingForward: false)
		#expect(textField.string == "say @member2047 ")

		completion.clear()
		textField.stringValue = "say @memberT"
		textField.setSelectedRange(NSRange(location: textField.string.utf16.count, length: 0))
		completion.complete(movingForward: true)
		#expect(textField.string == "say @_memberTrimmed ")
		completion.clear()
		textField.stringValue = "say @"
		textField.setSelectedRange(NSRange(location: textField.string.utf16.count, length: 0))
		completion.complete(movingForward: true)
		#expect(textField.string == "say @member2047 ")
		#expect(channel.findMember("member2047")?.totalWeight == 100)
		#expect(memberList.presentationRevision == publicationCount)
		#expect(cache.members(in: channel) == snapshot)
		#expect(cache.rebuildCount == 1)
	}

	/// The loading screen makes the field uneditable, which is what makes
	/// `shouldChangeText` refuse. The session must not then record a range for
	/// an edit that never happened, or the next Tab replaces from it.
	@Test("A refused completion changes neither the field nor the session")
	func completionLeavesNoSessionWhenTheEditIsRefused() {
		withSetting(Self.completionSuffixKey, setTo: ": ") {
			let session = TestServerSession()
			let channel = makeChannel(on: session, nicknames: ["Alice"])

			let host = hostWindow()
			let textField = makeTextField(in: host)
			let window = CompletionWindow()
			window.selectedSession = session
			window.selectedConversation = channel
			window.inputTextField = textField
			textField.stringValue = "Al"
			textField.setSelectedRange(NSRange(location: 2, length: 0))
			textField.isEditable = false

			let completion = InputCompletion(window: window)

			completion.complete(movingForward: true)
			#expect(textField.string == "Al")
			#expect(textField.selectedRange == NSRange(location: 2, length: 0))

			completion.complete(movingForward: true)
			#expect(textField.string == "Al")
		}
	}
}
