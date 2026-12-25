// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Which menu a right click opens, for what the reader pointed at.
@MainActor
@Suite("Transcript context menu", .serialized)
struct TranscriptContextMenuTests {
	/// What a character of the transcript can carry, and the menu it opens.
	enum Subject: String, CaseIterable {
		case image, link, nickname, channel, text
	}

	@Test("The first of image, link and nickname decides the menu", arguments: [
		([Subject.image, .link, .nickname], Subject.image),
		([.link, .nickname], .link),
		([.nickname], .nickname),
		([.channel], .channel),
		([], .text),
	])
	func menuFollowsPrecedence(carried: [Subject], expected: Subject) throws {
		try withTranscript { view in
			let titles = try menu(in: view, carrying: carried).items.map(\.title)
			#expect(titles.contains(marker(of: expected)))
			for other in Subject.allCases where other != expected {
				#expect(titles.contains(marker(of: other)) == false, "The menu also offers \(other)")
			}
		}
	}

	@Test("A fold summary's menu comes before everything else it carries")
	func foldComesFirst() throws {
		try withTranscript { view in
			view.clearLines()
			view.appendLines([line("joined", kind: .join)])
			let titles = try menu(in: view, at: 0, carrying: [.image, .link, .nickname]).items.map(\.title)
			#expect(titles.first == String(localized: .Transcript.expandMessages))
			for subject in Subject.allCases {
				#expect(titles.contains(marker(of: subject)) == false)
			}
		}
	}

	@Test("In a server console a nickname has no menu of its own and a channel has")
	func consoleNicknameFallsThrough() throws {
		try withTranscript(console: true) { view in
			let nickname = try menu(in: view, carrying: [.nickname]).items.map(\.title)
			#expect(nickname.contains(marker(of: .text)))
			#expect(nickname.contains(marker(of: .nickname)) == false)

			let channel = try menu(in: view, carrying: [.channel]).items.map(\.title)
			#expect(channel.contains(marker(of: .channel)))
		}
	}

	@Test("Show Original Message is offered for a message the transcript does not show")
	func originalMessageNeedsNoDisplayedLine() throws {
		try withTranscript { view in
			view.clearLines()
			view.appendLines([line("plain", replyTo: "only-stored")])
			let items = try menu(in: view, carrying: []).items
			let item = try #require(items.first { $0.command == .transcriptShowOriginalMessage })
			#expect(item.isEnabled)
			#expect(item.target != nil)
		}
	}

	@Test("Every item the transcript answers itself still has its target once the menu is built", arguments: [
		[Subject.image], [],
	])
	func itemsHaveLiveTargets(carried: [Subject]) throws {
		try withTranscript { view in
			view.clearLines()
			view.appendLines([line("plain", replyTo: "original")])
			let menu = try autoreleasepool { try menu(in: view, carrying: carried) }
			let actionable = menu.items.filter { $0.isEnabled && $0.action != nil }
			#expect(actionable.isEmpty == false)
			for item in actionable {
				#expect(item.target != nil, "\(item.title) has no target")
			}
		}
	}

	@Test("Deleting a message puts the command in the message field through the window")
	func deletionPrefillsTheCommand() {
		let style = SettingsKeys.Interaction.style.value
		defer { SettingsKeys.Interaction.style.value = style }
		SettingsKeys.Interaction.style.value = .conversation
		let session = ServerSession(config: ServerConfig())
		let conversation = Conversation(config: ConversationConfig(name: "#delete"))
		var prefilled: [(command: String, conversation: Conversation)] = []
		var sink = TranscriptCommandSink()
		sink.prefillInput = { command, _, conversation in
			prefilled.append((command, conversation))
			return true
		}
		let commands = TranscriptCommands(
			sink: sink, settings: TranscriptSettingsStore(), prompts: PromptRouter(registry: PendingPromptRegistry())
		)
		commands.deleteMessage(TranscriptMessageDeletionRequest(
			messageIdentifier: "abc", conversation: conversation, session: session
		))
		#expect(prefilled.map(\.command) == ["/redact abc "])
		#expect(prefilled.first?.conversation === conversation)
	}

	@Test("A command is put in the message field only for the conversation the window shows")
	func prefillNeedsTheSelectedConversation() {
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		let conversation = Conversation(config: ConversationConfig(name: "#delete"))
		let before = window.inputTextField.attributedStringValue.string
		#expect(TranscriptCommandSink.prefillInput(
			of: window, with: "/redact abc ", selecting: nil, for: conversation
		) == false)
		#expect(window.inputTextField.attributedStringValue.string == before)
	}

	@Test("The text view's editing commands are left out, with the separators they leave")
	func editingCommandsAreLeftOut() throws {
		try withTranscript { view in
			let font = NSMenuItem(title: "Font", action: nil, keyEquivalent: "")
			font.submenu = NSMenu()
			font.submenu?.addItem(withTitle: "Show Fonts", action: #selector(NSFontManager.orderFrontFontPanel(_:)), keyEquivalent: "")
			let speech = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
			speech.submenu = NSMenu()
			speech.submenu?.addItem(withTitle: "Start", action: #selector(NSTextView.startSpeaking(_:)), keyEquivalent: "")

			let menu = view.contextMenu(defaultItems: [
				NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: ""), .separator(),
				NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: ""),
				NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: ""),
				.separator(), font, .separator(), speech,
			])

			#expect(menu.items.prefix(3).map { $0.isSeparatorItem ? "-" : $0.title } == ["Copy", "-", "Speech"])
		}
	}

	@Test("The formatting menu is the message field's alone")
	func formattingMenuIsNotShared() {
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.configure()
		let title = window.formattingMenu.formatterMenu.title

		#expect(window.inputTextField.menu?.item(withTitle: title) != nil)
		#expect(NSTextView().menu?.item(withTitle: title) == nil)
	}

	private func marker(of subject: Subject) -> String {
		subject == .image ? String(localized: .Transcript.copyImage) : "\(subject.rawValue) item"
	}

	private func menuOf(_ subject: Subject) -> NSMenu {
		let menu = NSMenu()
		menu.addItem(NSMenuItem(title: marker(of: subject), action: nil, keyEquivalent: ""))
		return menu
	}

	/// The menu for one character, after giving it what `carried` names.
	private func menu(in view: TranscriptView, at location: Int? = nil, carrying carried: [Subject]) throws -> NSMenu {
		let storage = try #require(view.textView.textStorage)
		let location = location ?? (storage.string as NSString).range(of: "plain body").location
		try #require(location != NSNotFound)
		let character = NSRange(location: location, length: 1)
		for subject in carried {
			switch subject {
			case .image:
				// Text storage keeps an attachment only on the attachment character.
				storage.replaceCharacters(in: character, with: "\u{FFFC}")
				let attachment = NSTextAttachment()
				attachment.image = NSImage(size: NSSize(width: 4, height: 4))
				storage.addAttributes([
					.attachment: attachment, .transcriptInlineImage: "https://example.com/a.png",
				], range: character)
			case .link: try storage.addAttribute(.link, value: #require(URL(string: "https://example.com")), range: character)
			case .nickname:
				storage.addAttributes([
					.transcriptNickname: "bob", .transcriptAction: TranscriptAction.nickname("bob"),
				], range: character)
			case .channel: storage.addAttribute(.transcriptAction, value: TranscriptAction.channel("#other"), range: character)
			case .text: break
			}
		}
		view.isAdjustingSelection = true
		view.textView.setSelectedRange(NSRange(location: location, length: 0))
		view.isAdjustingSelection = false
		view.contextMenuTarget = view.selectedContextTarget()
		return view.contextMenu(defaultItems: [NSMenuItem(title: marker(of: .text), action: nil, keyEquivalent: "")])
	}

	private func withTranscript(
		console: Bool = false,
		commands: TranscriptCommandSink = TranscriptCommandSink(),
		_ body: (TranscriptView) throws -> Void
	) throws {
		let session = ServerSession(config: ServerConfig())
		var config = ConversationConfig(name: "#menu")
		config.generalEventMessageDisplay = .collapse
		let conversation = Conversation(config: config)
		conversation.associatedSession = session
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		var settings = TranscriptSettings.current()
		settings.showsDateChanges = false
		var commands = commands
		commands.linkMenu = { menuOf(.link) }
		commands.memberMenu = { menuOf(.nickname) }
		commands.channelNameMenu = { menuOf(.channel) }
		let controller = TranscriptController(
			item: console ? session : conversation, in: window,
			settings: TranscriptSettingsStore(read: { settings }, center: NotificationCenter()),
			commands: commands
		)
		defer {
			controller.tearDown(.preservingRemoval)
			window.close()
		}
		let view = controller.ensureBackingView()
		window.contentView = view
		view.appendLines([line("plain")])
		try withExtendedLifetime((session, conversation, controller)) {
			try body(view)
		}
	}

	private func line(
		_ identifier: String,
		kind: ChatLineKind = .privateMessage,
		replyTo original: String? = nil
	) -> TranscriptRow {
		let text = "\(identifier) body"
		return TranscriptRow(
			lineNumber: identifier, receivedAt: Date(timeIntervalSince1970: 0), nickname: "alice",
			memberType: .normal, lineType: kind, messageIdentifier: "message-\(identifier)",
			replyToMessageIdentifier: original, deliveryState: .none, deliveryFailureReason: nil,
			reactions: [:], markers: [], body: TranscriptBody(plainText: text, runs: [TranscriptTextRun(text: text)])
		)
	}
}
