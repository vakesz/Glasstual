// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import Observation
import SwiftUI

@MainActor
final class ServerEndpointListSheet: SheetSession {
	let model = ServerEndpointListModel()

	/// The endpoints the person accepted.
	private let onSave: ([ServerEndpoint]) -> Void

	init(window: MainWindow?, onSave: @escaping ([ServerEndpoint]) -> Void) {
		self.onSave = onSave
		super.init(window: window)
		installSheet()
	}

	private func installSheet() {
		let rootView = ServerEndpointListView(
			model: model,
			submit: { [weak self] in self?.submit() },
			cancel: { [weak self] in self?.cancel() }
		)
		setContent(rootView)
	}

	func start(with serverList: [ServerEndpoint]) {
		model.replace(with: serverList)
		startSheet()
	}

	override func submit() {
		guard let servers = model.validatedServers() else {
			return
		}

		onSave(servers)
		super.submit()
	}
}

struct ServerEndpointDraft: Identifiable, Equatable {
	let id: String
	var address: String
	var port: String
	var prefersSecuredConnection: Bool
	var transport: ServerTransport
	var webSocketPath: String

	/// Typing into the field is what turns the draft's secret into an
	/// instruction for the keychain; see ``passwordWasEdited``.
	var password: String {
		didSet {
			guard password != oldValue else { return }
			passwordWasEdited = true
		}
	}

	/** Whether the person typed into the password field.

	 The stored secret arrives after the sheet is on screen, so a draft that
	 nobody has touched is showing an empty field for a secret that may well
	 exist. Submitting that field as an edit is what deleted it, which is why an
	 untouched draft hands back the edit its endpoint already carried. */
	private(set) var passwordWasEdited = false

	private let storedPassword: PendingKeychainSecret

	init(server: ServerEndpoint) {
		id = server.uniqueIdentifier
		address = server.serverAddress
		port = String(server.serverPort)
		prefersSecuredConnection = server.prefersSecuredConnection
		transport = server.transport
		webSocketPath = server.webSocketPath
		/* Only an unflushed edit: reading the stored one is a synchronous
		 keychain lookup, and a draft is built for every endpoint in the list.
		 `ServerEndpointListModel` fills the rest in off the main actor. */
		storedPassword = server.pendingServerPassword
		password = server.pendingServerPassword.value(orStored: nil) ?? ""
	}

	/// Shows what the one keychain read found, leaving the draft untouched as
	/// far as submission is concerned.
	mutating func showStoredPassword(_ stored: String?) {
		password = storedPassword.value(orStored: stored) ?? ""
		passwordWasEdited = false
	}

	func validatedServer() -> Result<ServerEndpoint, ServerEndpointFault> {
		if let fault = ServerEndpointValidation.fault(
			address: address, port: port, transport: transport, webSocketPath: webSocketPath
		) {
			return .failure(fault)
		}
		guard let port = UInt16(port) else { return .failure(.port) }

		return .success(ServerEndpoint(
			uniqueIdentifier: id,
			serverAddress: address,
			serverPort: port,
			prefersSecuredConnection: prefersSecuredConnection,
			transport: transport,
			webSocketPath: webSocketPath,
			pendingServerPassword: passwordWasEdited ? .edited(password) : storedPassword
		))
	}
}

@Observable
final class ServerEndpointListModel {
	var entries: [ServerEndpointDraft] = []
	var selectedID: String?
	@ObservationIgnored private var passwordsTask: Task<Void, Never>?
	/// Reads passwords from the keychain, off the main actor.
	@ObservationIgnored var readSecrets: KeychainSecretLoader.Read = { await KeychainSecretLoader.read($0) }
	/// The passwords that could not be read, by endpoint. Their fields are off.
	private(set) var passwordReadErrors: [String: KeychainReadError] = [:]
	/// What the last validation found wrong, by endpoint, until the field it
	/// names is edited.
	private(set) var faultsByID: [String: ServerEndpointFault] = [:]

	var canMoveSelectionUp: Bool {
		guard let selectedIndex else { return false }
		return selectedIndex > entries.startIndex
	}

	var canMoveSelectionDown: Bool {
		guard let selectedIndex else { return false }
		return selectedIndex < entries.index(before: entries.endIndex)
	}

	private var selectedIndex: Int? {
		guard let selectedID else { return nil }
		return entries.firstIndex { $0.id == selectedID }
	}

	func replace(with servers: [ServerEndpoint]) {
		entries = servers.map(ServerEndpointDraft.init)
		selectedID = nil
		faultsByID = [:]
		passwordReadErrors = [:]
		storedServers = servers
		loadPasswords()
	}

	/// The endpoints the list started from, whose passwords the keychain holds.
	@ObservationIgnored private var storedServers: [ServerEndpoint] = []

	/// One keychain read for the whole list, off the main actor. The sheet runs
	/// it again when asked to after a failure.
	func loadPasswords() {
		passwordsTask?.cancel()
		passwordsTask = Task { [weak self, readSecrets, storedServers] in
			let secrets = await readSecrets(storedServers.map(\.keychainItem))
			self?.applyLoadedPasswords(secrets, for: storedServers)
		}
	}

	private func applyLoadedPasswords(_ secrets: KeychainSecrets, for servers: [ServerEndpoint]) {
		guard Task.isCancelled == false else { return }

		for server in servers {
			passwordReadErrors[server.uniqueIdentifier] = secrets.readError(for: server.keychainItem)
			// See `ServerEndpointDraft.passwordWasEdited`: an emptied field is
			// an edit too, so this asks what was typed into, not what is empty.
			guard let index = entries.firstIndex(where: { $0.id == server.uniqueIdentifier }),
			      entries[index].passwordWasEdited == false
			else { continue }

			entries[index].showStoredPassword(secrets.values[server.keychainItem])
		}
	}

	/// The first listed endpoint's read failure, which the sheet shows once for
	/// the whole list.
	var passwordReadError: KeychainReadError? {
		entries.lazy.compactMap { self.passwordReadErrors[$0.id] }.first
	}

	isolated deinit {
		passwordsTask?.cancel()
	}

	func addEntry() {
		let entry = ServerEndpointDraft(server: ServerEndpoint())
		entries.append(entry)
		selectedID = entry.id
	}

	func removeSelection() {
		guard let selectedID else { return }
		entries.removeAll { $0.id == selectedID }
		faultsByID[selectedID] = nil
		self.selectedID = nil
	}

	func moveEntries(from offsets: IndexSet, to destination: Int) {
		entries.move(fromOffsets: offsets, toOffset: destination)
	}

	/// The rows a drag carried, put back down at `destination`. A drop that
	/// names nothing this list holds — text dragged in from elsewhere — moves
	/// nothing.
	func moveEntries(identifiedBy identifiers: [String], to destination: Int) {
		let offsets = IndexSet(identifiers.compactMap { identifier in
			entries.firstIndex { $0.id == identifier }
		})
		guard offsets.isEmpty == false else { return }
		moveEntries(from: offsets, to: destination)
	}

	/// The address of one endpoint, by identity: a table column hands back the
	/// row's value rather than a binding into the list it came from.
	func address(for entryID: String) -> Binding<String> {
		binding(for: entryID, \.address, clearing: .address)
	}

	func port(for entryID: String) -> Binding<String> {
		binding(for: entryID, \.port, clearing: .port)
	}

	func password(for entryID: String) -> Binding<String> {
		binding(for: entryID, \.password)
	}

	func webSocketPath(for entryID: String) -> Binding<String> {
		binding(for: entryID, \.webSocketPath, clearing: .webSocketPath)
	}

	func transport(for entryID: String) -> Binding<ServerTransport> {
		Binding(
			get: { [weak self] in self?.entries.first { $0.id == entryID }?.transport ?? .irc },
			set: { [weak self] transport in self?.setTransport(transport, for: entryID) }
		)
	}

	/// Switches a row's transport, moving its port along when it is still the
	/// default of the transport it leaves.
	func setTransport(_ transport: ServerTransport, for entryID: String) {
		guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
		let server = ServerEndpointValidation.server(
			ServerEndpoint(
				serverPort: UInt16(entries[index].port) ?? 0,
				prefersSecuredConnection: entries[index].prefersSecuredConnection,
				transport: entries[index].transport
			),
			switchingTo: transport
		)
		entries[index].transport = transport
		entries[index].port = String(server.serverPort)
		clearFault(.port, for: entryID)
		clearFault(.webSocketPath, for: entryID)
	}

	func isSecured(for entryID: String) -> Binding<Bool> {
		Binding(
			get: { [weak self] in
				self?.entries.first { $0.id == entryID }?.prefersSecuredConnection ?? false
			},
			set: { [weak self] secured in self?.setSecured(secured, for: entryID) }
		)
	}

	private func binding(
		for entryID: String,
		_ keyPath: WritableKeyPath<ServerEndpointDraft, String>,
		clearing fault: ServerEndpointFault? = nil
	) -> Binding<String> {
		Binding(
			get: { [weak self] in self?.entries.first { $0.id == entryID }?[keyPath: keyPath] ?? "" },
			set: { [weak self] value in
				guard let self, let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
				entries[index][keyPath: keyPath] = value
				if let fault {
					clearFault(fault, for: entryID)
				}
			}
		)
	}

	func moveSelection(by offset: Int) {
		guard let selectedIndex else { return }
		let destination = selectedIndex + offset
		guard entries.indices.contains(destination) else { return }
		entries.swapAt(selectedIndex, destination)
	}

	func setSecured(_ secured: Bool, for entryID: String) {
		guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
		// Only the port and the flag come back out, so the secret plays no part.
		var server = ServerEndpoint(
			uniqueIdentifier: entries[index].id,
			serverAddress: entries[index].address,
			serverPort: UInt16(entries[index].port) ?? ConnectionDefaults.serverPort,
			prefersSecuredConnection: entries[index].prefersSecuredConnection,
			transport: entries[index].transport,
			pendingServerPassword: .unchanged
		)
		server = ServerEndpointValidation.server(server, preferringSecuredConnection: secured)
		entries[index].prefersSecuredConnection = server.prefersSecuredConnection
		entries[index].port = String(server.serverPort)
		clearFault(.port, for: entryID)
	}

	/// Drops the row's fault when it is about the field that changed.
	private func clearFault(_ fault: ServerEndpointFault, for entryID: String) {
		if faultsByID[entryID] == fault {
			faultsByID[entryID] = nil
		}
	}

	/// The faults the last validation found, in the order the sheet shows them
	/// under the table. One message per kind, because a list that repeats
	/// "enter a server address" once per row says nothing extra.
	var faults: [ServerEndpointFault] {
		let found = Set(faultsByID.values)
		return ServerEndpointFault.allCases.filter(found.contains)
	}

	func validatedServers() -> [ServerEndpoint]? {
		faultsByID = [:]
		var servers: [ServerEndpoint] = []

		/* An empty address is an invalid address, not a row to drop: silently
		 discarding it loses whatever else the user typed into it. */
		for entry in entries {
			switch entry.validatedServer() {
			case let .success(server):
				servers.append(server)
			case let .failure(fault):
				faultsByID[entry.id] = fault
			}
		}

		guard faultsByID.isEmpty else {
			// Selecting the first refused row is what points at the message.
			selectedID = entries.first { faultsByID[$0.id] != nil }?.id
			return nil
		}

		return servers
	}
}

/// Why an endpoint the person typed cannot become a `ServerEndpoint`, in the
/// order the fields are checked. The sheet shows one message per kind of fault.
nonisolated enum ServerEndpointFault: Error, Hashable, CaseIterable {
	case address
	case port
	case webSocketPath

	var message: LocalizedStringResource {
		switch self {
		case .address: .ServerProperties.valueYouEnteredIsNot
		case .port: .ServerProperties.enterAWholeNumberBetween1
		case .webSocketPath: .ServerProperties.invalidWebSocketPath
		}
	}
}

nonisolated enum ServerEndpointValidation {
	/// The first field that keeps the typed values from being an endpoint.
	static func fault(
		address: String,
		port: String,
		transport: ServerTransport,
		webSocketPath: String
	) -> ServerEndpointFault? {
		if validatedAddress(address) == nil {
			.address
		} else if validatedPort(port) == nil {
			.port
		} else if transport == .webSocket, !ServerTransport.isValidWebSocketPath(webSocketPath) {
			.webSocketPath
		} else {
			nil
		}
	}

	/// The address, or `nil` when it is not one. An empty address is not one
	/// either: a row nobody typed a host into cannot be connected to.
	static func validatedAddress(_ address: String) -> String? {
		address.isValidInternetAddress ? address : nil
	}

	static func validatedPort(_ port: String) -> UInt16? {
		guard port.isValidInternetPort else { return nil }

		return UInt16(port)
	}

	/** Moves the port with the switch, but only where it is still the default
	 for the other kind: a port the person chose is theirs to keep. */
	static func server(_ server: ServerEndpoint, preferringSecuredConnection prefers: Bool) -> ServerEndpoint {
		var updated = server
		updated.prefersSecuredConnection = prefers

		if server.serverPort == server.transport.defaultPort(secured: server.prefersSecuredConnection) {
			updated.serverPort = server.transport.defaultPort(secured: prefers)
		}

		return updated
	}

	/// Moves the port with the transport on the same terms: only a port still at
	/// the default of the transport being left.
	static func server(_ server: ServerEndpoint, switchingTo transport: ServerTransport) -> ServerEndpoint {
		var updated = server
		updated.switchTransport(to: transport)
		return updated
	}
}
