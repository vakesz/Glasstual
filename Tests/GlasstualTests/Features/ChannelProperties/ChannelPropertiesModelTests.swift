// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Channel properties model")
struct ChannelPropertiesModelTests {
	@Test("Saving and reopening channel properties preserves the event display choice")
	func generalEventDisplaySurvivesEditing() throws {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"))
		model.config.generalEventMessageDisplay = .collapse
		let stored = PropertyListModel.encode(model.submittedConfig)
		let restored = try #require(PropertyListModel.decode(ConversationConfig.self, from: stored))
		model.replace(with: restored)

		#expect(model.config.generalEventMessageDisplay == .collapse)
		#expect(model.submittedConfig.ignoreGeneralEventMessages == false)
	}

	/// `inlineMediaDisabled` and `inlineMediaEnabled` are the two halves of one
	/// override, and `TranscriptController.inlineMediaEnabledForView` reads
	/// exactly one of them depending on the application-wide setting. Editing
	/// both as independent switches leaves one of them inert and lets the pair
	/// contradict each other.
	@Test("The inline-media override edits the flag the global preference reads")
	func inlineMediaOverrideFollowsTheGlobalPreference() {
		let key = SettingsKeys.Messages.showInlineMedia
		let original = key.value
		defer { key.value = original }

		var config = ConversationConfig(name: "#example")
		config.inlineMediaDisabled = false
		config.inlineMediaEnabled = false
		let model = ChannelPropertiesModel(config: config)

		key.value = true
		#expect(model.overridesInlineMediaByDisabling)
		#expect(model.inlineMediaOverrideTitle == LocalizedStringResource.ChannelProperties.disableInlineMedia)
		#expect(model.inlineMediaOverride == false)
		model.inlineMediaOverride = true
		#expect(model.config.inlineMediaDisabled)
		#expect(model.config.inlineMediaEnabled == false)

		key.value = false
		#expect(model.overridesInlineMediaByDisabling == false)
		#expect(model.inlineMediaOverrideTitle == LocalizedStringResource.ChannelProperties.showInlineMedia)
		#expect(model.inlineMediaOverride == false)
		model.inlineMediaOverride = true
		#expect(model.config.inlineMediaEnabled)
	}

	/** The connection-less check is a union of the prefixes networks are known
	 to use, which is both too wide and too narrow. A server whose `CHANTYPES`
	 is narrower accepts a name here that it will refuse on the wire, and a
	 server whose `CHANTYPES` names a prefix the union does not include has
	 channels the sheet would never let the user save. */
	@Test("Validation follows the server's CHANTYPES when there is a connection")
	func validationFollowsTheServersChannelTypes() {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("CHANTYPES=#&!+")

		let exclamation = ChannelPropertiesModel(config: ConversationConfig(name: "!glasstual"), session: session)

		#expect(exclamation.channelNameIsValid)
		#expect(exclamation.validateForSubmission())

		// `~` is in the connection-less union but not in this server's answer.
		let tilde = ChannelPropertiesModel(config: ConversationConfig(name: "~glasstual"), session: session)

		#expect(tilde.channelNameIsValid == false)
		#expect(tilde.validateForSubmission() == false)
	}

	/** A sheet for a channel that does not exist yet opens on an empty field.
	 The name is already known to be unusable, but saying so beside the field —
	 in red, with a border around it — before anything has been typed tells the
	 person they got something wrong before they did anything. */
	@Test("An untouched field carries no message, and a refused save does")
	func theMessageWaitsForASaveToBeRefused() {
		let model = ChannelPropertiesModel(config: ConversationConfig())

		#expect(model.channelNameIsValid == false)
		#expect(model.channelNameValidationMessage == nil)

		#expect(model.validateForSubmission() == false)
		#expect(model.channelNameValidationMessage == String(localized: .ChannelProperties.pleaseEnterAProperlyFormattedChannel))

		// And it goes as soon as the name is one, without another save.
		model.config.name = "#glasstual"

		#expect(model.channelNameValidationMessage == nil)
	}

	@Test("A name another channel on the server already has is refused once saving is tried")
	func duplicateNameIsRefused() {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"), siblingNames: ["#macos", "#swift"])

		#expect(model.channelNameIsDuplicate)
		#expect(model.channelNameValidationMessage == nil)

		#expect(model.validateForSubmission() == false)
		#expect(model.channelNameValidationMessage == String(localized: .ChannelProperties.channelNameAlreadyExists))
	}

	@Test("A name no other channel has passes, and so does a sheet with no siblings")
	func uniqueNamePasses() {
		let unique = ChannelPropertiesModel(config: ConversationConfig(name: "#new"), siblingNames: ["#swift"])
		#expect(unique.channelNameIsDuplicate == false)
		#expect(unique.validateForSubmission())

		let alone = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"))
		#expect(alone.channelNameIsDuplicate == false)
		#expect(alone.validateForSubmission())
	}

	@Test("Only the name's first token is compared, as it is the one saved")
	func firstTokenIsCompared() {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift extra"), siblingNames: ["#SWIFT"])

		#expect(model.channelNameIsDuplicate)
	}

	@Test("A badly formatted name reports its format, not a duplicate")
	func formatComesBeforeDuplicate() {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "swift"), siblingNames: ["swift"])

		#expect(model.validateForSubmission() == false)
		#expect(model.channelNameValidationMessage == String(localized: .ChannelProperties.pleaseEnterAProperlyFormattedChannel))
	}

	@Test("The sibling list leaves out the channel being edited")
	func editedChannelIsNotItsOwnSibling() {
		var edited = ConversationConfig(name: "#swift")
		let other = ConversationConfig(name: "#macos")
		let names = ChannelPropertiesSheet.siblingNames(in: [edited, other], excluding: edited.uniqueIdentifier)
		#expect(names == ["#macos"])

		edited.name = "#swift"
		let model = ChannelPropertiesModel(config: edited, siblingNames: names)
		#expect(model.channelNameIsDuplicate == false)
		#expect(model.validateForSubmission())

		let added = ChannelPropertiesSheet.siblingNames(in: [edited, other], excluding: nil)
		#expect(added == ["#swift", "#macos"])
	}

	/** Two names are the same channel when the server's `CASEMAPPING` says so:
	 under `rfc1459` the brackets are the capitals of the braces. */
	@Test("The server's case mapping decides which names collide")
	func caseMappingDecidesDuplicates() {
		let rfc1459 = TestServerSession()
		rfc1459.supportInfo.processConfigurationData("CASEMAPPING=rfc1459")
		let folded = ChannelPropertiesModel(
			config: ConversationConfig(name: "#a[b"),
			session: rfc1459,
			siblingNames: ["#A{B"]
		)
		#expect(folded.channelNameIsDuplicate)

		let ascii = TestServerSession()
		ascii.supportInfo.processConfigurationData("CASEMAPPING=ascii")
		let distinct = ChannelPropertiesModel(
			config: ConversationConfig(name: "#a[b"),
			session: ascii,
			siblingNames: ["#A{B"]
		)
		#expect(distinct.channelNameIsDuplicate == false)
	}

	/** Every edit is re-validated, and against whatever answer is available at
	 the time: the sheet holds the connection weakly, so a session that goes away
	 mid-edit leaves the syntactic check behind rather than failing every name
	 from then on. */
	@Test("Editing a name re-validates it, and against the syntactic check once the session is gone")
	func editingRevalidates() throws {
		var session: TestServerSession? = TestServerSession()
		weak let weakSession = session
		session?.supportInfo.processConfigurationData("CHANTYPES=#")
		let model = ChannelPropertiesModel(config: ConversationConfig(), session: session)

		#expect(model.channelNameIsValid == false)

		// `&` is a channel prefix, but not one this server named.
		model.config.name = "&glasstual"

		#expect(model.channelNameIsValid == false)

		model.config.name = "#glasstual"

		#expect(model.channelNameIsValid)

		session = nil

		try #require(weakSession == nil, "the sheet must not be what keeps the connection alive")

		/* With no connection left to ask, the check falls back to the union of
		 prefixes networks are known to use — which does include `&`. */
		model.config.name = "&elsewhere"

		#expect(model.channelNameIsValid)

		model.config.name = "glasstual"

		#expect(model.channelNameIsValid == false)
	}

	@Test("The key length caption counts UTF-8 bytes of the token that will be sent")
	func keyLengthCountsSubmittedBytes() {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("KEYLEN=3")
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"), session: session)
		model.secretKey = "  é ignored"
		#expect(model.secretKeyLengthCaption == String(localized: .ChannelProperties.secretKeyLength(2, 3)))
		#expect(model.secretKeyIsTooLong == false)

		model.secretKey = "💬"
		#expect(model.secretKeyIsTooLong)
	}

	/** Emptying the key field used to submit `nil`, which the configuration
	 read as "no edit": the stored key stayed in the keychain, was sent on every
	 later JOIN, and came back the next time the sheet opened. */
	@Test("Emptying a loaded channel key asks for the stored key to go", .timeLimit(.minutes(1)))
	func emptiedChannelKeyIsCleared() async {
		let config = ConversationConfig(name: "#glasstual")
		#expect(config.keychainItem.write("stored-key"))
		defer { config.keychainItem.delete() }

		let model = ChannelPropertiesModel(config: config)
		await model.loadSecretKey()

		#expect(model.secretKey == "stored-key")
		#expect(model.submittedConfig.pendingSecretKey == .unchanged)

		model.secretKey = ""

		#expect(model.submittedConfig.pendingSecretKey == .cleared)

		model.secretKey = "  replacement trailing"

		#expect(model.submittedConfig.pendingSecretKey == .set("replacement"))
	}

	/// The key is read after the sheet is on screen, so saving before the read
	/// answers must not submit the still-empty field as an emptied one.
	@Test("Saving before the keychain answers leaves the channel key alone")
	func savingBeforeTheKeyLoadsKeepsIt() {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#glasstual"))

		#expect(model.secretKey.isEmpty)
		#expect(model.submittedConfig.pendingSecretKey == .unchanged)
	}

	/// A field the person has typed into keeps what they typed when the read
	/// lands afterwards, and a configuration already carrying an edit is not
	/// overwritten by what the keychain holds.
	@Test("The keychain read never overwrites an edit", .timeLimit(.minutes(1)))
	func keychainReadKeepsEdits() async {
		var config = ConversationConfig(name: "#glasstual")
		#expect(config.keychainItem.write("stored-key"))
		defer { config.keychainItem.delete() }

		let typed = ChannelPropertiesModel(config: config)
		typed.secretKey = "typed"
		await typed.loadSecretKey()

		#expect(typed.secretKey == "typed")

		config.pendingSecretKey = .cleared
		let cleared = ChannelPropertiesModel(config: config)
		await cleared.loadSecretKey()

		#expect(cleared.secretKey.isEmpty)
		#expect(cleared.submittedConfig.pendingSecretKey == .cleared)
	}

	@Test("A key typed here saves up to the server's limit in bytes, and not past it", arguments: [
		("éa", true), ("ééa", false), ("abc", true), ("abcd", false),
	])
	func typedKeyLengthDecidesSaving(key: String, saves: Bool) {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("KEYLEN=3")
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"), session: session)
		model.secretKey = key

		#expect(model.saveIsDisabled == !saves)
		#expect(model.validateForSubmission() == saves)
		#expect(model.validationFault?.message == (saves ? nil : model.secretKeyLengthCaption))
	}

	@Test("A stored key over the limit does not keep other settings from being saved")
	func storedLongKeyDoesNotBlock() async {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("KEYLEN=3")
		let config = ConversationConfig(name: "#swift")
		let model = ChannelPropertiesModel(config: config, session: session)
		model.readSecrets = KeychainReadStub.holding([config.keychainItem: "longer"])
		await model.loadSecretKey()

		#expect(model.secretKeyIsTooLong)
		#expect(model.saveIsDisabled == false)
		#expect(model.validateForSubmission())
	}

	@Test("A key that could not be read cannot be changed until it is")
	func unreadableKeyIsLocked() async {
		let config = ConversationConfig(name: "#swift")
		let model = ChannelPropertiesModel(config: config)
		model.readSecrets = KeychainReadStub.refusing
		await model.loadSecretKey()

		#expect(model.secretKeyReadError != nil)
		model.secretKey = "typed"
		#expect(model.secretKey.isEmpty)
		#expect(model.submittedConfig.pendingSecretKey == .unchanged)

		let generation = model.secretKeyLoadGeneration
		model.readSecretKeyAgain()
		#expect(model.secretKeyLoadGeneration != generation)
		model.readSecrets = KeychainReadStub.holding([config.keychainItem: "stored"])
		await model.loadSecretKey()

		#expect(model.secretKeyReadError == nil)
		#expect(model.secretKey == "stored")
	}

	@Test("Save writes no key the keychain could not be read for")
	func saveWaitsForAReadableKeychain() async {
		let keychain = KeychainWriteRecorder()
		let saves = ServerConfigSaveQueue()
		let sheet = ChannelPropertiesSheet(
			config: ConversationConfig(name: "#swift"), onSession: nil, siblingNames: [], savesCredentials: true,
			dependencies: ChannelPropertiesDependencies(
				prompts: PromptRouter(registry: PendingPromptRegistry()),
				credentials: keychain.persistence,
				saves: saves
			)
		) { _ in
			Issue.record("An unreadable key must not be replaced")
		}
		sheet.model.readSecrets = KeychainReadStub.refusing
		sheet.model.secretKey = "typed"

		sheet.submit()
		_ = await saves.waitForSaves().value

		#expect(await keychain.finishedBatches().isEmpty)
		#expect(sheet.model.isSaving == false)
		#expect(sheet.model.secretKey == "typed")
	}

	@Test("A change made elsewhere is ignored, followed or asked about, by what it would cost")
	func outsideChanges() {
		let stored = ConversationConfig(name: "#swift")
		var updated = stored
		updated.autoJoin.toggle()
		let model = ChannelPropertiesModel(config: stored)

		#expect(model.outsideChange(to: stored) == .ignore)
		#expect(model.outsideChange(to: updated) == .follow)

		model.config.defaultTopic = "edited"
		#expect(model.outsideChange(to: stored) == .ignore)
		#expect(model.outsideChange(to: updated) == .ask)

		// Kept once, the same change is not asked about again.
		model.keepEdits(over: updated)
		#expect(model.outsideChange(to: updated) == .ignore)
		#expect(model.config.defaultTopic == "edited")

		model.replace(with: updated)
		#expect(model.hasUnsavedChanges == false)
		model.secretKey = "typed"
		#expect(model.outsideChange(to: stored) == .ask)
	}

	@Test("A duration chosen in the mute picker becomes the end it leads to")
	func muteChoice() throws {
		let model = ChannelPropertiesModel(config: ConversationConfig(name: "#swift"))
		#expect(model.muteChoice == .off)

		model.muteChoice = .start(.oneHour)
		let end = try #require(model.config.mutedUntil)
		#expect(abs(end.timeIntervalSinceNow - 3600) < 60)
		#expect(model.muteChoice == .until(end))
		model.muteChoice = .start(.untilTurnedOff)
		#expect(model.muteChoice == .start(.untilTurnedOff))
		#expect(model.isMuted)
		model.muteChoice = .off
		#expect(model.hasUnsavedChanges == false)
	}

	@Test("A mute that ends while other edits are open is shown without a question, unless it was edited")
	func muteEndingElsewhere() {
		var stored = ConversationConfig(name: "#swift")
		stored.mutedUntil = .now.addingTimeInterval(3600)
		var ended = stored
		ended.mutedUntil = nil

		let model = ChannelPropertiesModel(config: stored)
		model.config.defaultTopic = "edited"
		model.followMute(of: ended)
		#expect(model.outsideChange(to: ended) == .ignore)
		#expect(model.muteChoice == .off)
		#expect(model.config.defaultTopic == "edited")

		let editor = ChannelPropertiesModel(config: stored)
		editor.muteChoice = .start(.untilTurnedOff)
		editor.followMute(of: ended)
		#expect(editor.outsideChange(to: ended) == .ask)
		#expect(editor.muteChoice == .start(.untilTurnedOff))
	}
}
