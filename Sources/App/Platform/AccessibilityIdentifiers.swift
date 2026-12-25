// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The accessibility identifiers an external Accessibility client finds the
 application's controls by.

 Identifiers are not spoken and not shown; they are how `Tests/E2EHarness`
 addresses a control without depending on its title, its position or the
 language the application runs in. The harness compiles this file too, so it
 holds Foundation only, and `AccessibilityIdentifiersTests` pins the values.

 Overloads that take an application type are declared beside that type. */
enum AccessibilityIdentifier {
	// MARK: - Menus

	/// What `NSMenuItem.identifier` is prefixed with for a ``MenuCommand``.
	/// AppKit exports a menu item's identifier as its accessibility identifier.
	static let menuPrefix = "menu."

	static func menu(_ command: String) -> String {
		menuPrefix + command
	}

	// MARK: - Alerts

	/// An alert button, by the response it gives.
	static func alertDefaultButton(_ alert: String) -> String {
		alert + "-default"
	}

	static func alertAlternateButton(_ alert: String) -> String {
		alert + "-alternate"
	}

	static func alertOtherButton(_ alert: String) -> String {
		alert + "-other"
	}

	/// The certificate trust sheet shown when a server's certificate does not
	/// validate. Its default button is Continue and its alternate is Cancel,
	/// identified the way an alert's are.
	static let certificateTrust = "certificate-trust"

	/// The question asked before the account password goes to an unverified server.
	/// Its default button is Don't Send and its alternate is Send Password.
	static let credentialConsent = "credential-consent"

	/// The question asked when a server takes none of the modern cipher suites.
	/// Its default button is Don't Connect and its alternate is Connect.
	static let legacyCipherApproval = "legacy-cipher-approval"
	/// The question whether to sign in or create an account.
	static let accountRequired = "account-required"

	/// The confirmation a kick, ban or account ban asks for. Its default button
	/// applies the action.
	static let moderationConfirmation = "moderation-confirmation"

	/// The question about a secure DCC peer seen for the first time. Its default
	/// button is Trust and Remember, its alternate Cancel and its other Trust Once.
	static let dccCertificateFirstUse = "dcc-certificate-first-use"

	/// The warning about a secure DCC peer whose certificate differs from the
	/// saved one. Its default button is Cancel and its alternate replaces the
	/// saved certificate.
	static let dccCertificateChanged = "dcc-certificate-changed"

	/// The question a `DCC CHAT` or `DCC SCHAT` offer asks. Its default button
	/// is Accept and its alternate Decline.
	static let dccChatOffer = "dcc-chat-offer"

	// MARK: - Questions in the conversation

	/// The line saying questions wait in other conversations, and its button.
	static let promptElsewhere = "prompt-elsewhere"
	static let promptElsewhereShow = "prompt-elsewhere-show"
	/// What the last typed answering command had to say.
	static let promptFeedback = "prompt-feedback"

	/// A further question waiting in the conversation on screen.
	static let promptMoreHere = "prompt-more-here"

	/// The card of question `number` above the message field, when the
	/// question is not also an alert.
	static func promptCard(_ number: Int) -> String {
		"prompt-card-\(number)"
	}

	/// A button of question `number`'s card, named by the word that answers
	/// with it, when the question is not also an alert.
	static func promptButton(_ number: Int, _ keyword: String) -> String {
		"prompt-\(number)-\(keyword)"
	}

	/// The field, the "don't ask again" switch and the line naming the answering
	/// commands of the card `card`.
	static func promptField(card: String) -> String {
		card + "-field"
	}

	static func promptRemember(card: String) -> String {
		card + "-remember"
	}

	static func promptHint(card: String) -> String {
		card + "-hint"
	}

	// MARK: - Onboarding

	static let onboardingWindow = "onboarding-window"
	static let onboardingContinue = "onboarding-continue"
	static let onboardingFinish = "onboarding-finish"
	static let onboardingSkip = "onboarding-skip"
	static let onboardingBack = "onboarding-back"

	static let onboardingNickname = "onboarding-nickname"
	static let onboardingRealName = "onboarding-real-name"
	static let onboardingAlternateNickname = "onboarding-alternate-nickname"
	static let onboardingSummary = "onboarding-summary"
	static let networkPickerList = "network-picker-list"
	static let networkAddress = "network-address"
	static let networkPort = "network-port"

	static let onboardingNetworkTLS = "onboarding-network-tls"
	static let onboardingNetworkSASL = "onboarding-network-sasl"
	static let onboardingConnectWhenFinished = "onboarding-connect-when-finished"
	/// The network picker's Custom Server row, which the onboarding network
	/// step and the connection sheet share.
	static let networkPickerCustomServer = "network-picker-custom-server"

	/// The content of one onboarding step, named after the step.
	static func onboardingStep(_ name: String) -> String {
		"onboarding-step-" + name
	}

	/// The two choices of the step that asks how Glasstual asks.
	static let onboardingInteractionDialogs = "onboarding-interaction-dialogs"
	static let onboardingInteractionConversation = "onboarding-interaction-conversation"

	// MARK: - Settings

	static let settingsSidebar = "settings-sidebar"
	static let settingsAppLanguage = "settings-app-language"
	static let settingsKnownCertificates = "settings-known-certificates"
	static let settingsConfirmQuit = "settings-confirm-quit"
	static let settingsTranscriptFont = "settings-transcript-font"
	static let settingsInteractionStyle = "settings-interaction-style"
	/// The transcript theme preset menu in Settings ▸ Style.
	static let settingsThemePreset = "settings-theme-preset"
	static let settingsImport = "settings-import"
	static let settingsExport = "settings-export"
	static let settingsRecoveryPreview = "settings-recovery-preview"
	static let settingsExportIncludeCommands = "settings-export-include-commands"
	static let settingsExportSave = "settings-export-save"
	static let settingsTransferPreview = "settings-transfer-preview"
	static let settingsTransferCommit = "settings-transfer-commit"
	static let settingsTransferCancel = "settings-transfer-cancel"
	static let settingsTransferResultConfirm = "settings-transfer-result-confirm"

	/// One row of the Settings sidebar, named after its page.
	static func settingsPage(_ name: String) -> String {
		"settings-page-" + name
	}

	/// A Settings text field, named after the key it edits.
	static func settingsField(_ key: String) -> String {
		"settings-field-" + key
	}

	/// One choice of the interaction style picker, named after its case.
	static func settingsInteractionStyle(_ style: String) -> String {
		settingsInteractionStyle + "-" + style
	}

	/// One preset of the theme preset menu, named after its case.
	static func settingsThemePreset(_ preset: String) -> String {
		settingsThemePreset + "-" + preset
	}

	/// One setting an import preview lists, named after its stored key.
	static func settingsTransferChange(_ key: String) -> String {
		"settings-transfer-change-" + key
	}

	// MARK: - Server Properties

	static let serverPropertiesSave = "server-properties-save"
	static let serverPropertiesRevert = "server-properties-revert"
	/// The Save, Don't Save and Cancel alert closing an edited window asks.
	static let serverPropertiesCloseReview = "server-properties-close-review"
	static let serverPropertiesConnectionName = "server-properties-connection-name"
	static let serverPropertiesServerPassword = "server-password"
	static let serverPropertiesNicknamePassword = "server-nickserv-password"
	static let serverPropertiesProxyPassword = "server-proxy-password"
	static let serverPropertiesBearerToken = "server-sasl-bearer-token"
	static let serverConnectionType = "server-connection-type"
	static let serverWebSocketPath = "server-websocket-path"
	static let serverEndpointTransport = "server-endpoint-transport"
	static let serverEndpointPath = "server-endpoint-path"
	static let serverIdentityIcon = "server-identity-icon"

	static func serverIdentityColor(_ color: String) -> String {
		"server-identity-color-" + color
	}

	/// One row of the Server Properties sidebar, named after its pane.
	static func serverPropertiesPane(_ name: String) -> String {
		"server-properties-pane-" + name
	}

	/// The Sign In with SASL switch, the mechanism menu and the switch that
	/// keeps to the chosen mechanism.
	static let serverPropertiesSASLEnabled = "server-sasl-enabled"
	static let serverPropertiesSASLMechanism = "server-sasl-mechanism"
	static let serverPropertiesSASLMechanismOnly = "server-sasl-mechanism-only"
	static let serverPropertiesSASLReauthenticates = "server-sasl-reauthenticates"

	/// One choice of the mechanism menu: `automatic`, or a mechanism's wire name.
	static func serverPropertiesSASLMechanism(_ choice: String) -> String {
		serverPropertiesSASLMechanism + "-" + choice
	}

	/// The Profile pane's display name field and its Update and Remove buttons.
	static let serverProfileDisplayName = "server-profile-display-name"
	static let serverProfilePronouns = "server-profile-pronouns"
	static let serverProfileStatusMessage = "server-profile-status-message"
	static let serverProfileHomepage = "server-profile-homepage"
	static let serverProfileUpdate = "server-profile-update"
	static let serverProfileClear = "server-profile-clear"
	static let serverProfileAvatarURL = "server-profile-avatar-url"
	static let serverProfileColorEnabled = "server-profile-color-enabled"
	static let serverProfileColorHex = "server-profile-color-hex"
	static let serverProfileColor = "server-profile-color"
	static let serverProfileStatus = "server-profile-status"
	static let serverProfileProgress = "server-profile-progress"
	static let serverProfileRevert = "server-profile-revert"
	static let serverProfileDisplayNameError = "server-profile-error-display-name"
	static let serverProfilePronounsError = "server-profile-error-pronouns"
	static let serverProfileStatusMessageError = "server-profile-error-status-message"
	static let serverProfileHomepageError = "server-profile-error-homepage"
	static let serverProfileAvatarURLError = "server-profile-error-avatar-url"
	static let serverProfileColorError = "server-profile-error-color"

	// MARK: - Known certificates

	static let knownCertificatesTable = "known-certificates-table"
	static let knownCertificatesRemove = "known-certificates-remove"
	static let knownCertificatesRemoveAll = "known-certificates-remove-all"
	static let knownCertificatesDone = "known-certificates-done"

	static func knownCertificatesCopy(_ id: String) -> String {
		"known-certificates-copy-" + id
	}

	static func knownCertificatesCreate(_ id: String) -> String {
		"known-certificates-create-" + id
	}

	// MARK: - Sign In Again

	static let saslSignInMechanism = "sasl-sign-in-mechanism"
	static let saslSignInSubmit = "sasl-sign-in-submit"
	/// What the exchange came to, named for which way it went.
	static let saslSignInSucceeded = "sasl-sign-in-succeeded"
	static let saslSignInFailed = "sasl-sign-in-failed"

	// MARK: - Register Account

	static let accountRegistrationSheet = "account-registration-sheet"
	static let accountRegistrationAccount = "account-registration-account"
	static let accountRegistrationEmail = "account-registration-email"
	static let accountRegistrationPassword = "account-registration-password"
	static let accountRegistrationPasswordVerify = "account-registration-password-verify"
	static let accountRegistrationCode = "account-registration-code"
	static let accountRegistrationSubmit = "account-registration-submit"
	static let accountRegistrationSuccess = "account-registration-success"
	static let accountRegistrationCancel = "account-registration-cancel"
	static let accountRegistrationStatus = "account-registration-status"
	static let accountRegistrationError = "account-registration-error"

	/// The message under one field, named after the field.
	static func accountRegistrationError(_ field: String) -> String {
		accountRegistrationError + "-" + field
	}

	// MARK: - Uploads to a server's file host

	/// The sheet that asks before files are uploaded, and the host it names.
	static let fileUploadSheet = "file-upload-sheet"
	static let fileUploadHost = "file-upload-host"
	static let fileUploadConfirm = "file-upload-confirm"
	static let fileUploadCancel = "file-upload-cancel"
	/// An upload above the message field.
	static let fileUploadRow = "file-upload-row"
	static let fileUploadRowError = "file-upload-row-error"
	static let fileUploadRowCancel = "file-upload-row-cancel"
	static let fileUploadRowRetry = "file-upload-row-retry"
	static let fileUploadRowDismiss = "file-upload-row-dismiss"
	/// The offer to upload a long paste as a text file.
	static let fileUploadOfferText = "file-upload-offer-text"
	static let fileUploadOfferDismiss = "file-upload-offer-dismiss"

	// MARK: - File transfers

	static let fileTransfersWindow = "file-transfers-window"
	static let fileTransfersStart = "file-transfers-start"
	static let fileTransfersStop = "file-transfers-stop"

	static let fileTransfersShowCertificate = "file-transfer-show-certificate"

	/// The parts of one transfer's row, each named after the transfer.
	static let fileTransferFilenamePrefix = "file-transfer-filename-"
	/// The lock beside a secure transfer's name.
	static let fileTransferSecurityPrefix = "file-transfer-security-"

	static func fileTransferRow(_ id: String) -> String {
		"file-transfer-row-" + id
	}

	static func fileTransferFilename(_ id: String) -> String {
		fileTransferFilenamePrefix + id
	}

	static func fileTransferSecurity(_ id: String) -> String {
		fileTransferSecurityPrefix + id
	}

	static func fileTransferRequested(_ id: String) -> String {
		"file-transfer-requested-" + id
	}

	static func fileTransferBytes(_ id: String) -> String {
		"file-transfer-bytes-" + id
	}

	static func fileTransferStatus(_ id: String) -> String {
		"file-transfer-status-" + id
	}

	/// A pack asked of an XDCC bot that has not offered it yet, named after
	/// the request.
	static let xdccRequestRowPrefix = "xdcc-request-row-"

	static func xdccRequestRow(_ id: String) -> String {
		xdccRequestRowPrefix + id
	}

	static func xdccRequestCancel(_ id: String) -> String {
		"xdcc-request-cancel-" + id
	}

	// MARK: - Transcript banners

	/// The banner over a conversation missing messages the server still has,
	/// and its Load button.
	static let missingHistoryBanner = "missing-history-banner"
	static let missingHistoryLoad = "missing-history-load"
	/// The banner over a window of stored history, and its Return to Live button.
	static let historyWindowBanner = "history-window-banner"
	static let historyReturnToLive = "history-return-to-live"
	/// The button that sets an unreadable history file aside and starts a new one.
	static let historyStartNew = "history-start-new"
	static let historyRetry = "history-retry"
	static let serverHistoryRetry = "server-history-retry"
	static let historyRecovery = "history-recovery"
	static let historyUpgradeProgress = "history-upgrade-progress"
	static let originalMessageBanner = "original-message-banner"
	static let originalMessageDismiss = "original-message-dismiss"

	// MARK: - History search

	/// The toolbar button that shows the sender and date filters.
	static let scrollbackSearchFilters = "scrollback-search-filters"
	/// The list of messages a search found.
	static let scrollbackSearchResults = "scrollback-search-results"
	static let scrollbackSearchSender = "scrollback-search-sender"
	static let scrollbackSearchDates = "scrollback-search-dates"

	// MARK: - Mentions

	static let mentionsTable = "mentions-table"
	static let mentionsServerFilter = "mentions-server-filter"
	/// The toolbar button that asks before it clears, and the button that does.
	static let mentionsClear = "mentions-clear"
	static let mentionsClearConfirm = "mentions-clear-confirm"

	// MARK: - Channel list

	static let serverChannelListUpdate = "server-channel-list-update"
	static let serverChannelListJoin = "server-channel-list-join"
	static let serverChannelListFilters = "server-channel-list-filters"
	static let serverChannelListMinimumUsers = "server-channel-list-minimum-users"

	// MARK: - People

	static let addressBookList = "address-book-list"
	static let addressBookAdd = "address-book-add"
	static let addressBookRemove = "address-book-remove"
	static let addressBookAddIgnore = "address-book-add-ignore"
	static let addressBookAddTracking = "address-book-add-tracking"
	static let addressBookEntryHostmask = "address-book-entry-hostmask"
	static let addressBookEntrySave = "address-book-entry-save"

	/// One entry of the People list, named after its hostmask.
	static func addressBookEntry(_ hostmask: String) -> String {
		"address-book-entry-" + hostmask
	}

	// MARK: - Command palette

	static let commandPaletteField = "command-palette-field"
	static let commandPaletteResults = "command-palette-results"

	/// One result of the command palette, named after its entry: a menu item's
	/// own identifier, or `slash.<command>`, `settings.<pane>` and
	/// `conversation.<identifier>`.
	static func commandPaletteRow(_ entry: String) -> String {
		"command-palette-row-" + entry
	}

	// MARK: - Main window

	static let mainWindow = "main-window"
	static let transcript = "channel-transcript"
	static let messageInput = "message-input"
	static let sidebar = "sidebar"
	static let sidebarFilter = "sidebar-filter"
	static let memberList = "member-list"
	static let slashCommandDiscovery = "slash-command-discovery"
	static let serverChannelList = "server-channel-list"

	/// One command the slash command list offers.
	static func slashCommand(_ name: String) -> String {
		"slash-command-" + name
	}

	/// A row of the sidebar's Favorites section, named after what it stands for.
	static func sidebarFavorite(_ identifier: String) -> String {
		"sidebar-favorite-" + identifier
	}

	/** A sidebar row: `sidebar-row-<kind>-<name>`.

	 The row's accessibility value says where it stands: ``SidebarRowState``. */
	static func sidebarRow(_ kind: String, _ name: String) -> String {
		"sidebar-row-\(kind)-\(name)"
	}

	/// The bell of a muted conversation's sidebar row, inside that row.
	static let sidebarRowMuted = "sidebar-row-muted"

	/// Channel Properties: what the channel notifies about, and its mute.
	static let channelPropertiesNotifications = "channel-properties-notifications"
	static let channelPropertiesMute = "channel-properties-mute"

	/// The main window's Add Server toolbar button.
	static let toolbarAddServer = "toolbar-add-server"
	/// The Add Server button of the empty state shown when no server is set up.
	static let emptyStateAddServer = "empty-state-add-server"

	/// The line above the message field that says what is typed next answers
	/// a message, in public or privately, and the button that drops the reply.
	static let inputReplyBanner = "input-reply-banner"
	static let inputPrivateReplyBanner = "input-private-reply-banner"
	static let inputReplyCancel = "input-reply-cancel"

	/// The member list's heading. Its accessibility value is the member count.
	static let memberCount = "member-count"

	/// One member's row in the member list, named after the nickname.
	static func memberRow(_ nickname: String) -> String {
		"member-row-" + nickname
	}
}

/// The accessibility value of a sidebar row.
enum SidebarRowState: String {
	/// A server that is connected and registered.
	case connected
	/// A server that is not, including one that is still connecting.
	case disconnected
	/// A channel the user is in.
	case joined
	/// A channel the user is not in, or a conversation that is not active.
	case notJoined = "not-joined"
}
