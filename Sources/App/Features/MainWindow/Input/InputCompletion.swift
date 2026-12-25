// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol

@MainActor
protocol InputCompletionWindow: AnyObject {
	var inputTextField: InputField! { get }
	var selectedSession: ServerSession? { get }
	var selectedConversation: Conversation? { get }
}

extension MainWindow: InputCompletionWindow {}

/// The settings a completion follows, read each time Tab is pressed.
struct InputCompletionSettings {
	/// What follows a nickname completed at the start of the field.
	var suffix: String
	var omitsWhitespace: Bool
	/// Whether completing replaces the rest of the word after the caret.
	var cutsForward: Bool
	var includesDeveloperCommands: Bool

	static var stored: InputCompletionSettings {
		InputCompletionSettings(
			suffix: SettingsKeys.Input.tabCompletionSuffix.storedValue ?? "",
			omitsWhitespace: SettingsKeys.Input.tabCompletionNoWhitespace.value,
			cutsForward: SettingsKeys.Input.tabCompletionCutForward.value,
			includesDeveloperCommands: SettingsKeys.Commands.developerMode.value
		)
	}
}

/// Completes the nickname, channel name or command at the caret.
@MainActor
final class InputCompletion {
	private weak var window: (any InputCompletionWindow)?
	/// The names of the installed scripts, offered as commands.
	private let scriptCommands: () -> [String]
	private let settings: () -> InputCompletionSettings
	private var session: CompletionSession?

	init(
		window: any InputCompletionWindow,
		scriptCommands: @escaping () -> [String] = { [] },
		settings: @escaping () -> InputCompletionSettings = { .stored }
	) {
		self.window = window
		self.scriptCommands = scriptCommands
		self.settings = settings
	}

	func complete(movingForward: Bool) {
		guard let textView = window?.inputTextField else {
			return
		}

		textView.window?.makeFirstResponder(textView)

		let selection = textView.selectedRange()
		let text = textView.string
		let settings = settings()

		let conversationIdentifier = window?.selectedConversation?.uniqueIdentifier

		if session?.canContinue(text: text, selection: selection, in: conversationIdentifier) != true {
			let channelPrefixes = window?.selectedSession?.supportInfo.channelNamePrefixes ?? ["#"]
			guard let request = CompletionRequest(
				textValue: text, selection: selection, channelPrefixes: channelPrefixes, settings: settings
			) else {
				clear()
				return
			}

			session = CompletionSession(
				request: request,
				candidates: candidates(for: request, settings: settings),
				conversationIdentifier: conversationIdentifier,
				currentText: text
			)
		}

		guard var session, let candidate = session.selectCandidate(movingForward: movingForward) else {
			clear()
			return
		}
		let completedValue = session.request.prefix + candidate

		NSSpellChecker.shared.ignoreWord(completedValue, inSpellDocumentWithTag: textView.spellCheckerDocumentTag)
		apply(completedValue, in: textView, session: &session, settings: settings)
		self.session = session
	}

	func clear() {
		session = nil
	}

	private func candidates(for request: CompletionRequest, settings: InputCompletionSettings) -> [String] {
		let pattern = request.searchPattern

		if request.kind == .command {
			let commands = CommandIndex.candidates(
				includingDeveloperCommands: settings.includesDeveloperCommands,
				scriptCommands: scriptCommands()
			)

			return InputCompletionCandidates.commands(commands.map(\.name), completing: pattern)
		}

		guard let session = window?.selectedSession else {
			return []
		}

		/* What the selected server considers the same name. */
		let caseMapping = session.supportInfo.caseMapping
		let conversation = window?.selectedConversation

		if request.kind == .channelName {
			return InputCompletionCandidates.channelNames(
				selected: conversation?.name,
				others: session.conversationList.filter { $0 !== conversation }.map(\.name),
				completing: pattern,
				caseMapping: caseMapping
			)
		}

		guard let conversation else {
			return []
		}

		/* Decay once, here: doing it inside the comparator mutated the values the
		 sort was ordering by. A member is a value, so the decay is written back
		 through the channel rather than seen through a shared reference. */
		conversation.decayMemberConversations()

		return InputCompletionCandidates.nicknames(
			of: conversation.memberList,
			completing: pattern,
			caseMapping: caseMapping,
			favoringServerStaff: session.environment.settings.memberListSortFavorsServerStaff,
			otherNames: [ApplicationInfo.applicationName()]
				+ (session.supportInfo.networkName.map { [$0] } ?? [])
		)
	}

	private func completionSuffix(for session: CompletionSession, settings: InputCompletionSettings) -> String? {
		let request = session.request
		let whitespace = CharacterSet.whitespaces
		var newCompletionSuffix: String?
		var whitespaceAlreadyInPosition = request.originalSuffix.unicodeScalars.last.map(whitespace.contains) ?? false
		let whitespaceContainedByCachedSuffix = whitespaceAlreadyInPosition

		if !whitespaceAlreadyInPosition {
			let text = session.currentText as NSString
			// text.length, not length - 1: the last character index is a valid
			// place for whitespace to already be, and excluding it appended a
			// second space at the end of the line.
			let maximumCompletionSuffixEndPoint = text.length
			let nextCharacterInRange = NSMaxRange(request.suffixRange)

			if nextCharacterInRange < maximumCompletionSuffixEndPoint,
			   (whitespace as NSCharacterSet).characterIsMember(text.character(at: nextCharacterInRange))
			{
				whitespaceAlreadyInPosition = true
			}
		}

		if request.kind == .nickname, request.isAtStart {
			let userCompletionSuffix = settings.suffix

			if whitespaceAlreadyInPosition {
				if userCompletionSuffix.unicodeScalars.last.map(whitespace.contains) == true {
					if !whitespaceContainedByCachedSuffix, userCompletionSuffix.utf16.count > 1 {
						newCompletionSuffix = String(userCompletionSuffix.dropLast())
					} else if whitespaceContainedByCachedSuffix {
						newCompletionSuffix = userCompletionSuffix
					}
				} else {
					newCompletionSuffix = userCompletionSuffix
				}
			} else if userCompletionSuffix.isEmpty {
				if !settings.omitsWhitespace {
					newCompletionSuffix = " "
				}
			} else {
				newCompletionSuffix = userCompletionSuffix
			}
		} else if !whitespaceAlreadyInPosition {
			newCompletionSuffix = " "
		}

		return newCompletionSuffix
	}

	private func apply(
		_ completedValue: String,
		in textView: FormattedTextView,
		session: inout CompletionSession,
		settings: InputCompletionSettings
	) {
		let request = session.request
		var replacementRange = NSRange(
			location: request.searchRange.location,
			length: request.searchRange.length + request.suffixRange.length
		)
		let replacementValue = completedValue + (completionSuffix(for: session, settings: settings) ?? "")

		/* The session records the text and selection the completion produced, so
		 a refused edit has to end the session rather than record an edit that
		 never happened: the next Tab would replace a range computed from it. */
		guard textView.shouldChangeText(in: replacementRange, replacementString: replacementValue) else {
			clear()
			return
		}

		textView.replaceCharacters(in: replacementRange, with: replacementValue)
		textView.didChangeText()

		replacementRange.length = replacementValue.utf16.count

		let newSelectionRange = NSRange(location: NSMaxRange(replacementRange), length: 0)
		textView.scrollRangeToVisible(newSelectionRange)
		textView.setSelectedRange(newSelectionRange)
		session.selectionAfterCompletion = newSelectionRange
		session.request.suffixRange = NSRange(
			location: NSMaxRange(request.searchRange),
			length: replacementRange.length - request.searchRange.length
		)
		session.currentText = textView.string
	}
}

/** One word being completed by repeated presses of Tab.

 The candidates are settled when the session starts. A join, a part or a
 message between two presses then cannot change which name comes next. */
struct CompletionSession {
	var request: CompletionRequest
	let candidates: [String]
	/// The conversation whose members the candidates are.
	let conversationIdentifier: String?
	var currentText: String
	var selectionAfterCompletion: NSRange?
	private var selectedCandidateIndex: Int?

	init(request: CompletionRequest, candidates: [String], conversationIdentifier: String?, currentText: String) {
		self.request = request
		self.candidates = candidates
		self.conversationIdentifier = conversationIdentifier
		self.currentText = currentText
	}

	func canContinue(text: String, selection: NSRange, in conversationIdentifier: String?) -> Bool {
		selectedCandidateIndex != nil &&
			self.conversationIdentifier == conversationIdentifier &&
			selectionAfterCompletion == selection &&
			currentText.isEmpty == false &&
			currentText == text
	}

	/// Moves to the next or previous candidate, or to the first one. `nil` when
	/// nothing completes the word.
	mutating func selectCandidate(movingForward: Bool) -> String? {
		guard candidates.isEmpty == false else { return nil }

		let index = if let previous = selectedCandidateIndex {
			(previous + (movingForward ? 1 : candidates.count - 1)) % candidates.count
		} else {
			0
		}

		selectedCandidateIndex = index
		return candidates[index]
	}
}
