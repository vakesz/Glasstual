// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import IRCProtocol
import Observation
import SwiftUI

/** The connection details the network step is filling in.

 Choosing a network replaces the whole draft rather than assigning field by
 field, so there is one description of what a selection means and no order in
 which a half-applied selection can be observed. */
struct OnboardingNetworkDraft: Equatable {
	var serverAddress = ""
	var serverPortText = String(ConnectionDefaults.serverPortSecure)
	var serverPort: UInt16 {
		get { validServerPort ?? 0 }
		set { serverPortText = String(newValue) }
	}

	var validServerPort: UInt16? {
		let text = serverPortText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty, text.utf8.allSatisfy({ (48 ... 57).contains($0) }),
		      let port = UInt16(text), port > 0 else { return nil }
		return port
	}

	var prefersSecuredConnection = true
	var accountName = ""
	var accountPassword = ""
	var usesSASL = true

	init() {}

	init(network: Network?, accountName: String) {
		if let network {
			serverAddress = network.serverAddress
			serverPort = network.serverPort
			prefersSecuredConnection = network.prefersSecuredConnection
			usesSASL = network.saslSupported
		}
		self.accountName = accountName
	}
}

/** The first connection onboarding offers to make.

 The shared list says which network is chosen; this is everything the step adds
 to that answer -- the address and port to connect to, the account to log in as,
 and which of the network's suggested channels to open. */
@Observable
final class OnboardingNetworkPickerModel {
	/// Which of the bundled networks is chosen, as the shared list keeps it.
	let networks: NetworkPickerListModel

	var draft = OnboardingNetworkDraft()
	var selectedChannels: Set<String> = []

	private var defaultNickname = ""
	private var accountNameEdited = false

	init(networkList: NetworkList = NetworkList()) {
		networks = NetworkPickerListModel(networkList: networkList)
		networks.selectionDidChange = { [weak self] in
			self?.applySelection()
		}
	}

	var selectedNetwork: Network? {
		networks.selectedNetwork
	}

	var hasSelection: Bool {
		networks.hasSelection
	}

	var selectedNetworkRequiresRegistration: Bool {
		selectedNetwork?.registration == .required
	}

	/// Whether the chosen row logs in with an account at all. A custom server
	/// might; a network that runs no services does not.
	var accountFieldsApply: Bool {
		selectedNetwork?.accountFieldsApply ?? (networks.selection == .customServer)
	}

	var saslIsSupported: Bool {
		selectedNetwork?.saslSupported ?? (networks.selection == .customServer)
	}

	var registrationNote: String? {
		selectedNetwork?.registrationNote
	}

	var websiteURL: URL? {
		guard let website = selectedNetwork?.website else { return nil }
		return URL(string: website)
	}

	var suggestedChannels: [String] {
		selectedNetwork?.suggestedChannels ?? []
	}

	/// The suggested channels the person left ticked, in the network's order.
	var channelsToJoin: [String] {
		suggestedChannels.filter { selectedChannels.contains($0) }
	}

	func updateDefaultNickname(_ nickname: String) {
		defaultNickname = nickname
		if accountNameEdited == false {
			draft.accountName = nickname
		}
	}

	/// Takes what was typed. A field that hands back the text it was given was
	/// not edited.
	func setAccountName(_ name: String) {
		guard name != draft.accountName else { return }
		accountNameEdited = true
		draft.accountName = name
	}

	func setPrefersSecuredConnection(_ secured: Bool) {
		if let port = draft.validServerPort {
			let endpoint = ServerEndpoint(serverAddress: draft.serverAddress, serverPort: port,
			                              prefersSecuredConnection: draft.prefersSecuredConnection)
			draft.serverPort = ServerEndpointValidation.server(endpoint, preferringSecuredConnection: secured).serverPort
		}
		draft.prefersSecuredConnection = secured
	}

	// MARK: - A network named in the address field

	/// The bundled network whose name was typed as a custom server's address.
	private var typedNetwork: Network? {
		guard networks.selection == .customServer else { return nil }
		return networks.networkList.network(named: draft.serverAddress.trimmed)
	}

	/** Chooses the network whose name was typed, as if its row had been clicked.

	 For when typing is over: a name can also be how a longer address starts.
	 The account the person typed stays. */
	func chooseTypedNetwork() {
		guard let network = typedNetwork else { return }
		let typed = draft
		let keepsAccountName = accountNameEdited
		networks.selection = NetworkPickerOption(network: network).id
		draft.accountPassword = typed.accountPassword
		if keepsAccountName {
			setAccountName(typed.accountName)
		}
	}

	// MARK: - Validation

	var serverAddressProblem: String? {
		guard hasSelection, typedNetwork == nil else { return nil }
		let address = draft.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
		return address.isValidInternetAddress
			? nil
			: CommonValidationStrings.invalidServerAddress
	}

	var serverPortProblem: String? {
		guard hasSelection else { return nil }
		return draft.validServerPort != nil ? nil : String(localized: .Onboarding.enterAPortBetween1)
	}

	/// Whether the account name is part of the connection. The field starts out
	/// holding the nickname, which on its own names no account.
	private var usesAccountName: Bool {
		accountNameEdited || draft.accountPassword.isEmpty == false
	}

	var accountProblem: String? {
		guard hasSelection, usesAccountName else { return nil }
		let account = draft.accountName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard account.isEmpty || account.isHostmaskUsername else {
			return String(localized: .Onboarding.invalidAccount)
		}
		return draft.accountPassword.rangeOfCharacter(from: .controlCharacters) == nil
			? nil
			: String(localized: .Onboarding.invalidAccount)
	}

	/// Leaving the network step without a selection is a supported choice, so
	/// only a half-filled selection blocks Continue.
	var isValid: Bool {
		serverAddressProblem == nil && serverPortProblem == nil && accountProblem == nil
	}

	/// The connection the step describes, or `nil` when it describes none.
	func serverConfig() -> ServerConfig? {
		guard hasSelection, isValid else { return nil }

		let normalizedAddress = draft.serverAddress
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased()
		var config = ServerConfig()
		config.usesSASL = draft.usesSASL && saslIsSupported
		config.connectionName = selectedNetwork?.networkName ?? normalizedAddress
		config.serverList = [
			ServerEndpoint(
				serverAddress: normalizedAddress,
				serverPort: draft.serverPort,
				prefersSecuredConnection: draft.prefersSecuredConnection
			),
		]

		if draft.accountPassword.isEmpty == false {
			config.pendingNicknamePassword = PendingKeychainSecret(draft.accountPassword)
		}
		if usesAccountName, let name = draft.accountName.trimmed.nonEmpty {
			config.username = name
		}

		return config
	}

	private func applySelection() {
		accountNameEdited = false
		draft = OnboardingNetworkDraft(network: selectedNetwork, accountName: defaultNickname)
		selectedChannels = Set(suggestedChannels)
	}
}
