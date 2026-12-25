// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Observation

@MainActor
@Observable
final class ServerPropertiesModel {
	/// The edits as they stand, secrets excepted.
	var draft: ServerPropertiesDraft
	/// What the window last loaded or saved, which is what an edit is measured
	/// against.
	var savedDraft: ServerPropertiesDraft

	var isSaving = false
	var selection: ServerPropertiesSelection = .general
	var selectedChannelID: String?
	var selectedHighlightID: String?

	/** The text of the keychain-backed fields.

	 Each one starts empty, holds whatever the one keychain read finds, and is
	 only written back to the keychain when the person typed into it. The read
	 lands after the window is on screen, so an untouched field may be empty for
	 a secret that exists; submitting it as an edit would delete the secret. */
	var secretTexts: [SecretField: String] = [:]

	/// The fields the person has typed into. Every other field keeps whatever
	/// edit the configuration already carried.
	var editedSecretFields: Set<SecretField> = []

	/// What the last keychain read came to, by item, the channel keys and every
	/// endpoint's password included. Empty until it answers.
	var loadedSecrets = KeychainSecrets()

	/// Reads secrets from the keychain, off the main actor.
	@ObservationIgnored var readSecrets: KeychainSecretLoader.Read = { await KeychainSecretLoader.read($0) }

	/// The client-side certificate the connection sends, or `nil` when it sends
	/// none.
	var certificate: ClientCertificateDetails?

	/// Why the last SASL ECDSA key import failed, shown beside the key controls
	/// until the next key change.
	var signingKeyError: String?

	var submission = SubmissionGate()
	/// Whether the primary endpoint's fault kept the endpoint list from opening.
	var refusedEndpointList = false

	/// The live bouncer networks of the connection being edited. `nil` for a
	/// connection that does not exist yet.
	var bouncerNetworks: BouncerNetworksModel?

	/// The live profile of the connection being edited. `nil` for a connection
	/// that does not exist yet.
	var profile: ServerProfileModel?

	/// The bundled network catalog the Server Address field completes against.
	let networkList: NetworkList

	/// Whether this edits a connection that does not exist until it is saved.
	let isNewServer: Bool

	/** The network list a new connection starts on, until a row is chosen.

	 `nil` for a connection that already exists — there is nothing to start it
	 from — and again once a template has been applied, which is what moves the
	 sheet on to the form. */
	var templatePicker: NetworkPickerListModel?

	/** The port and TLS state the field overwrote when it last matched a
	 network, kept so that typing a host no network claims can put them back.

	 A network fills both fields in, which throws away whatever was there; the
	 person who then types their own host is owed what they had, not the last
	 network's defaults. */
	@ObservationIgnored var valuesReplacedByNetwork: PrimaryServerValues?

	/// The address text this last resolved, so re-running the resolution over an
	/// unchanged field neither re-applies a network nor restores anything.
	@ObservationIgnored var lastResolvedAddressText: String

	/// Set while a network is being written into the fields, so the write does
	/// not read as another edit of the address.
	@ObservationIgnored var isApplyingNetwork = false

	/// A port as the field spells it, beside the TLS state that went with it.
	struct PrimaryServerValues {
		let port: String
		let secured: Bool
	}

	/// `offersTemplates` opens the sheet on the network list rather than the
	/// form; it is what the New Server sheet asks for.
	init(config: ServerConfig, networkList: NetworkList = NetworkList(), offersTemplates: Bool = false) {
		let draft = ServerPropertiesDraft(config: config, networkList: networkList)
		self.draft = draft
		savedDraft = draft
		self.networkList = networkList
		isNewServer = offersTemplates
		templatePicker = offersTemplates ? NetworkPickerListModel(networkList: networkList) : nil
		lastResolvedAddressText = draft.serverAddress
		if config.bouncerNetwork != nil {
			selection = .channelList
		}
		showLoadedSecrets()
	}

	// MARK: - The draft's fields

	var config: ServerConfig {
		get { draft.config }
		set { draft.config = newValue }
	}

	var serverAddress: String {
		get { draft.serverAddress }
		set { draft.serverAddress = newValue }
	}

	var serverPort: String {
		get { draft.serverPort }
		set { draft.serverPort = newValue }
	}

	var proxyAddress: String {
		get { draft.proxyAddress }
		set { draft.proxyAddress = newValue }
	}

	var proxyPort: String {
		get { draft.proxyPort }
		set { draft.proxyPort = newValue }
	}

	var proxyUsername: String {
		get { draft.proxyUsername }
		set { draft.proxyUsername = newValue }
	}

	var alternateNicknames: String {
		get { draft.alternateNicknames }
		set { draft.alternateNicknames = newValue }
	}

	var connectCommands: String {
		get { draft.connectCommands }
		set { draft.connectCommands = newValue }
	}

	/// Whether the connection is one network of a bouncer account.
	var isBouncerNetwork: Bool {
		config.bouncerNetwork != nil
	}

	var displayedChannels: [ConversationConfig] {
		config.conversationList.filter { $0.type == .channel }
	}

	/// Starts over from `config`. The secrets come from the last keychain read.
	func replace(with config: ServerConfig) {
		draft = ServerPropertiesDraft(config: config, networkList: networkList)
		savedDraft = draft
		forgetNetworkResolution()
		submission.reset()
		refusedEndpointList = false
		editedSecretFields = []
		showLoadedSecrets()
	}

	func submittedConfig() -> ServerConfig? {
		guard validate() else { return nil }
		var result = draft.submittedConfig(primaryServer: primaryServerForSubmission())
		for field in SecretField.allCases {
			result[keyPath: field.pendingSecret] = submittedSecret(field, pending: result[keyPath: field.pendingSecret])
		}
		return result
	}

	// MARK: - Endpoints

	var primaryServer: ServerEndpoint? {
		config.serverList.first
	}

	func storePrimaryServer(_ server: ServerEndpoint) {
		config.replacePrimaryServer(with: server)
	}

	/// The primary endpoint as the fields on screen describe it. Validation
	/// refuses an unreadable port first; without it the endpoint keeps its own.
	func primaryServerForSubmission() -> ServerEndpoint {
		var primary = primaryServer ?? ServerEndpoint()
		primary.serverAddress = resolvedPrimaryServerAddress
		primary.serverPort = UInt16(serverPort) ?? primary.serverPort
		primary.pendingServerPassword = submittedSecret(.serverPassword, pending: primary.pendingServerPassword)
		return primary
	}

	/// The endpoints as the list sheet starts from them, or `nil` when the
	/// primary endpoint's own fields cannot be read yet.
	func serverListForEditing() -> [ServerEndpoint]? {
		guard primaryServerFault == nil else {
			refusedEndpointList = true
			selection = .general
			return nil
		}
		refusedEndpointList = false
		var edited = config
		edited.replacePrimaryServer(with: primaryServerForSubmission())
		return edited.serverList
	}

	/// Takes the endpoints the list sheet collected, their secrets included.
	func applyServerList(_ servers: [ServerEndpoint]) {
		config.serverList = servers
		draft.showPrimaryServer(networkList: networkList)
		forgetNetworkResolution()
		editedSecretFields.remove(.serverPassword)
		showLoadedSecrets()
	}

	/// Turns TLS on or off for the primary endpoint, moving the port with it the
	/// way the endpoint-list sheet does.
	func setPrimaryServerSecured(_ secured: Bool) {
		var server = primaryServer ?? ServerEndpoint()
		server.serverPort = UInt16(serverPort) ?? server.serverPort
		server = ServerEndpointValidation.server(server, preferringSecuredConnection: secured)
		serverPort = String(server.serverPort)
		storePrimaryServer(server)
	}

	var primaryServerIsSecured: Bool {
		get { primaryServer?.prefersSecuredConnection ?? false }
		set { setPrimaryServerSecured(newValue) }
	}

	/// IRC or WebSocket for the primary endpoint. Switching moves a port that
	/// is still the old transport's default to the new one's.
	var primaryServerTransport: ServerTransport {
		get { primaryServer?.transport ?? .irc }
		set {
			var server = primaryServer ?? ServerEndpoint()
			server.serverPort = UInt16(serverPort) ?? 0
			server = ServerEndpointValidation.server(server, switchingTo: newValue)
			serverPort = String(server.serverPort)
			storePrimaryServer(server)
		}
	}

	var primaryWebSocketPath: String {
		get { primaryServer?.webSocketPath ?? "/" }
		set {
			var server = primaryServer ?? ServerEndpoint()
			server.webSocketPath = newValue
			storePrimaryServer(server)
		}
	}

	/** Takes a `ws://` or `wss://` URL typed or pasted into the address field
	 apart into the fields it describes. Returns whether the text was one. */
	@discardableResult
	func applyPastedAddress(_ text: String) -> Bool {
		guard let address = WebSocketAddress(text) else { return false }
		var server = primaryServer ?? ServerEndpoint()
		server.serverAddress = address.host
		server.serverPort = address.port
		server.prefersSecuredConnection = address.secured
		server.transport = .webSocket
		server.webSocketPath = address.path
		storePrimaryServer(server)
		serverAddress = address.host
		serverPort = String(address.port)
		return true
	}
}

extension String {
	var trimmed: String {
		trimmingCharacters(in: .whitespacesAndNewlines)
	}
}
