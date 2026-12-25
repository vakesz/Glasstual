// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import Observation
import SwiftUI

enum ChannelPropertiesSection: Int, CaseIterable, Identifiable {
	case general
	case defaults

	var id: Int {
		rawValue
	}

	var title: LocalizedStringResource {
		switch self {
		case .general: .ChannelProperties.general
		case .defaults: .ChannelProperties.defaults
		}
	}
}

@MainActor
@Observable
final class ChannelPropertiesModel {
	var isSaving = false
	var config: ConversationConfig
	var selection: ChannelPropertiesSection = .general
	let channelNameIsEditable: Bool

	/// Whether the name in the field is one the server would accept.
	var channelNameIsValid: Bool {
		isChannelName(config.name.firstToken)
	}

	/** Whether another channel of the same server already has this name, as the
	 server's case mapping compares names. The channel being edited is not among
	 the siblings. */
	var channelNameIsDuplicate: Bool {
		let name = foldedName(config.name.firstToken)
		guard name.isEmpty == false else { return false }
		return siblingNames.contains { foldedName($0) == name }
	}

	/// Why the name cannot be saved, once saving has been tried.
	var channelNameValidationMessage: String? {
		submission.shown(channelNameFault)
	}

	private var channelNameFault: String? {
		if channelNameIsValid == false {
			return String(localized: .ChannelProperties.pleaseEnterAProperlyFormattedChannel)
		}
		return channelNameIsDuplicate ? String(localized: .ChannelProperties.channelNameAlreadyExists) : nil
	}

	/// What stops the channel from being saved: its name, or a key typed here
	/// that is longer, in bytes, than the server accepts.
	var validationFault: (section: ChannelPropertiesSection, message: String)? {
		if let channelNameFault {
			return (.general, channelNameFault)
		}
		if secretKeyWasEdited, secretKeyIsTooLong, let secretKeyLengthCaption {
			return (.general, secretKeyLengthCaption)
		}
		return nil
	}

	/// Whether Save is off. The key's message shows while it is typed, so Save
	/// goes with it; the name's waits for a refused save.
	var saveIsDisabled: Bool {
		channelNameValidationMessage != nil || (channelNameFault == nil && validationFault != nil)
	}

	private var submission = SubmissionGate()

	/// The configuration the sheet last loaded, which edits are measured
	/// against.
	private var baseline: ConversationConfig

	/// The names of the server's other channels.
	private let siblingNames: [String]

	/** The connection whose ISUPPORT decides what a channel name looks like.

	 Weak because the sheet outlives nothing and the session outlives the sheet;
	 a session that goes away mid-edit simply leaves the syntactic check behind,
	 which is what a sheet opened without one uses anyway. */
	private weak var session: ServerSession?

	/** The key field's text.

	 It starts from the unflushed edit alone, holds whatever the one keychain
	 read finds, and is only submitted as an edit once the person typed into it.
	 The read lands after the sheet is on screen, so an untouched field that
	 submitted its empty text would delete the key the sheet had not finished
	 showing. */
	var secretKey: String {
		get { secretKeyText }
		set {
			guard newValue != secretKeyText, secretKeyReadError == nil else { return }
			secretKeyText = newValue
			secretKeyWasEdited = true
		}
	}

	private var secretKeyText: String
	private var secretKeyWasEdited = false

	/// Reads secrets from the keychain, off the main actor.
	@ObservationIgnored var readSecrets: KeychainSecretLoader.Read = { await KeychainSecretLoader.read($0) }

	/// Why the stored key could not be read. The field is off until it is.
	private(set) var secretKeyReadError: KeychainReadError?

	/// Changes whenever the stored key has to be read again, which the view
	/// keys its loading task on.
	private(set) var secretKeyLoadGeneration = 0

	init(config: ConversationConfig, session: ServerSession? = nil, siblingNames: [String] = []) {
		self.config = config
		baseline = config
		self.session = session
		self.siblingNames = siblingNames
		channelNameIsEditable = config.name.isEmpty
		secretKeyText = config.pendingSecretKey.value(orStored: nil) ?? ""
	}

	// MARK: - Changes made elsewhere

	var hasUnsavedChanges: Bool {
		config != baseline || secretKeyWasEdited
	}

	/// Shows a mute that ended or changed elsewhere, unless the mute was edited
	/// here. That alone is no reason to ask about the other edits.
	func followMute(of config: ConversationConfig) {
		guard self.config.notifications.mute == baseline.notifications.mute else { return }
		self.config.notifications.mute = config.notifications.mute
		baseline.notifications.mute = config.notifications.mute
	}

	/// What the sheet does about the channel being reconfigured elsewhere.
	enum OutsideChange: Equatable {
		/// Nothing the sheet shows changed.
		case ignore
		/// There are no edits to lose, so the sheet shows the new settings.
		case follow
		/// There are edits, so the person decides.
		case ask
	}

	func outsideChange(to config: ConversationConfig) -> OutsideChange {
		guard config != baseline else { return .ignore }
		return hasUnsavedChanges ? .ask : .follow
	}

	/// Keeps the edits over `config`, which is what they are measured against
	/// from here on. A name the server changed is not an edit's to keep.
	func keepEdits(over config: ConversationConfig) {
		baseline = config
		if channelNameIsEditable == false {
			self.config.name = config.name
		}
	}

	/// What the channel set about itself on the server, read-only and shown
	/// only while profiles are shown. `nil` when it set nothing.
	var serverProfile: UserProfile? {
		guard let session, session.environment.settings.showsServerProfiles,
		      let channel = session.findConversation(config.name), channel.isChannel,
		      channel.channelProfile.displayName != nil || channel.channelProfile.avatar != nil
		else { return nil }

		return channel.channelProfile
	}

	var notificationLevel: NotificationLevel {
		get { config.effectiveNotificationLevel }
		set { config.notifications.level = newValue }
	}

	/// One row of the mute picker.
	enum MuteChoice: Hashable {
		case off
		/// The timed mute already running, by its end.
		case until(Date)
		case start(MuteDuration)
	}

	/// The mute as the picker shows it. A duration counts from when it is
	/// chosen, so the picker then shows the end it leads to.
	var muteChoice: MuteChoice {
		get {
			switch config.notifications.activeMute(at: .now) {
			case .off: .off
			case let .until(end): .until(end)
			case .untilTurnedOff: .start(.untilTurnedOff)
			}
		}
		set {
			config.notifications.mute = switch newValue {
			case .off: .off
			case let .until(end): .until(end)
			case let .start(duration): duration.mute(from: .now)
			}
		}
	}

	/// Whether the channel is muted, with or without an end. Muting it here has
	/// none.
	var isMuted: Bool {
		get { config.notifications.isMuted(at: .now) }
		set { config.notifications.mute = newValue ? .untilTurnedOff : .off }
	}

	/** The channel's inline-media override, which is one switch and not two.

	 `inlineMediaDisabled` and `inlineMediaEnabled` are the two halves of one
	 override, and
	 `TranscriptController.inlineMediaEnabledForView` consults exactly one of them
	 depending on the application-wide setting. Editing both leaves whichever
	 does not match the setting inert, and lets the channel end up asking for
	 media to be hidden and shown at the same time. */
	var overridesInlineMediaByDisabling: Bool {
		SettingsKeys.Messages.showInlineMedia.value
	}

	var inlineMediaOverrideTitle: LocalizedStringResource {
		overridesInlineMediaByDisabling
			? .ChannelProperties.disableInlineMedia
			: .ChannelProperties.showInlineMedia
	}

	var inlineMediaOverride: Bool {
		get { overridesInlineMediaByDisabling ? config.inlineMediaDisabled : config.inlineMediaEnabled }
		set {
			if overridesInlineMediaByDisabling {
				config.inlineMediaDisabled = newValue
			} else {
				config.inlineMediaEnabled = newValue
			}
		}
	}

	@discardableResult
	func validateForSubmission() -> Bool {
		submission.attempt()
		guard let fault = validationFault else { return true }
		selection = fault.section
		return false
	}

	var submittedConfig: ConversationConfig {
		var result = config
		result.name = config.name.firstToken
		result.label = Self.trimmedOrNil(config.label)
		result.defaultModes = Self.trimmedOrNil(config.defaultModes)
		result.defaultTopic = Self.trimmedOrNil(config.defaultTopic)
		result.pendingSecretKey = secretKeyWasEdited
			? .edited(secretKey.firstToken)
			: config.pendingSecretKey
		return result
	}

	func replace(with config: ConversationConfig) {
		self.config = config
		baseline = config
		submission.reset()
		/* The replacement is what the channel now stores, and saving it may have
		 rewritten the keychain item, so the field starts over and reads it
		 again rather than trusting the last read. */
		secretKeyWasEdited = false
		secretKeyText = config.pendingSecretKey.value(orStored: nil) ?? ""
		readSecretKeyAgain()
	}

	func readSecretKeyAgain() {
		secretKeyLoadGeneration += 1
	}

	/** Reads the stored channel key off the main actor and shows it, unless
	 the field has been typed into — an emptied field included — or the
	 configuration already carries an edit of its own. */
	func loadSecretKey() async {
		let item = config.keychainItem
		let secrets = await readSecrets([item])

		guard Task.isCancelled == false, item == config.keychainItem else { return }

		secretKeyReadError = secrets.readError(for: item)
		guard secretKeyWasEdited == false, case .unchanged = config.pendingSecretKey else { return }
		secretKeyText = secrets.values[item] ?? ""
	}

	/** The server's limit on a channel key against what is used of it. `nil`
	 when no connection has advertised one, because a limit nobody named would
	 be a guess. */
	private var secretKeyLimit: ServerLengthLimit? {
		guard let session else { return nil }

		return ServerLengthLimit(using: secretKey.firstToken, maximum: session.supportInfo.maximumKeyLength)
	}

	/// What to say under the password field about the server's key length: the
	/// bytes used, or a warning once the key is longer than the server accepts.
	var secretKeyLengthCaption: String? {
		guard let session, let limit = secretKeyLimit else { return nil }
		guard limit.isExceeded else {
			return String(localized: .ChannelProperties.secretKeyLength(limit.used, limit.maximum))
		}

		return String(localized: .ChannelProperties.secretKeyTooLong(session.networkNameAlt, limit.maximum))
	}

	var secretKeyIsTooLong: Bool {
		secretKeyLimit?.isExceeded ?? false
	}

	/** Whether the server this channel belongs to would call `candidate` a
	 channel name.

	 The connection-less check is a union of the prefixes networks are known to
	 use, which is both too wide and too narrow: it accepts a `~channel` on a
	 server that has no such type, and refuses a name under any `CHANTYPES` the
	 list does not happen to include, so the name could never be saved. When
	 there is a session to ask, its ISUPPORT is the answer. */
	private func isChannelName(_ candidate: String) -> Bool {
		guard candidate.isEmpty == false else {
			return false
		}

		guard let session else {
			return candidate.isChannelName
		}

		return candidate.isChannelName(on: session)
	}

	/// A name folded the way the server compares channel names. A sheet with no
	/// connection assumes the RFC 1459 mapping, the widest the protocol defines.
	private func foldedName(_ name: String) -> String {
		session?.casefoldNickname(name) ?? IRCCaseFolding.fold(name, using: .rfc1459)
	}

	/// What an edited optional field is worth once it is saved: its text without
	/// the whitespace around it, or nothing at all when that leaves it empty.
	private static func trimmedOrNil(_ value: String?) -> String? {
		let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return trimmed.isEmpty ? nil : trimmed
	}
}
