// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os
import Security

private let connectionLifecycleLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "ConnectionLifecycle"
)

extension ServerSession {
	/// Application shutdown starts while accepted settings saves are still
	/// draining, before each session begins its own teardown.
	var canContinueConnecting: Bool {
		!isTerminating && environment.services.applicationState?.applicationIsTerminating != true
			&& config.bouncerNetwork?.isRemoved != true
	}

	/** `allowsLegacyCipherSuites` offers the suites without forward secrecy for
	 this one attempt, and only to the endpoint set in `endpoints.pending`. */
	func connect(
		_ mode: SessionConnectMode = .normal,
		bypassProxy: Bool = false,
		allowsLegacyCipherSuites: Bool = false
	) {
		guard config.bouncerNetwork?.isRemoved != true else {
			printDebugInformation(toConsole: String(localized: .Bouncer.networkRemovedNotice))
			return
		}
		connect(
			mode,
			bypassProxy: bypassProxy,
			allowsLegacyCipherSuites: allowsLegacyCipherSuites,
			retryingServerIdentifier: nil
		)
	}

	private func connect(
		_ mode: SessionConnectMode,
		bypassProxy: Bool,
		allowsLegacyCipherSuites: Bool,
		retryingServerIdentifier: String?
	) {
		guard canContinueConnecting, connectionState.canConnect else {
			return
		}
		guard SystemSleepState.isSleeping == false else {
			connectionLifecycleLogger.info("Refusing to connect because the system is sleeping")
			return
		}
		let configurationSnapshot = config
		let requestedEndpoint = endpoints.pending
		let diagnostics = ConnectionDiagnostics()
		diagnostics.record(.requested)
		guard var socketConfig = takeConnectionEndpoint(retryingServerIdentifier: retryingServerIdentifier) else { return }
		socketConfig.diagnostics = diagnostics
		cancelConnectCommandSettling()
		connectType = mode
		if mode == .normal {
			away.resetForNewConnection()
		}
		disconnectType = .normal
		connectionState.beginPreparation()
		stopReconnectTimer()
		reconnect.isEnabled = true
		output?.updateTitle(for: self)
		announceConnectionAttempt(mode, to: socketConfig)
		sessionCredentials.forget()
		if credentialConsent?.covers(host: socketConfig.serverAddress, port: socketConfig.serverPort) != true {
			credentialConsent = nil
		}
		ServerSessionWillConnect(subject: self).post()

		socketConfig.apply(configurationSnapshot, bypassProxy: bypassProxy)
		/* The user agreed for one host and port. An endpoint that could not be
		 used, or a policy that moved the port, leads somewhere else. */
		socketConfig.allowsLegacyCipherSuites = allowsLegacyCipherSuites
			&& socketConfig.serverAddress == requestedEndpoint?.host
			&& socketConfig.serverPort == requestedEndpoint?.port
		let startupIdentifier = startup.identifier
		let loadCredentials = sessionCredentials.load
		let selectedServer = endpoints.current
		let conversationConfigs = conversationList.map(\.config)
		let attempt = ConnectAttempt(
			snapshot: configurationSnapshot,
			requestedEndpoint: requestedEndpoint,
			selectedServer: selectedServer,
			conversationConfigs: conversationConfigs,
			items: configurationSnapshot.keychainItems + conversationConfigs.map(\.keychainItem)
				+ (selectedServer.map { [$0.keychainItem] } ?? []),
			socketConfig: socketConfig,
			mode: mode,
			bypassProxy: bypassProxy
		)
		startup.credentialTask = Task { [weak self] in
			let stored = await loadCredentials(attempt.items)
			guard !Task.isCancelled, let self, !isTerminating, isConnecting, startup.identifier == startupIdentifier else { return }
			finishConnecting(attempt, stored: stored)
		}
	}

	private func announceConnectionAttempt(_ mode: SessionConnectMode, to socketConfig: ConnectionConfig) {
		if mode == .reconnect {
			printDebugInformation(toConsole: String(localized: .IRC.miscellaneousMessagesRelatedReconnecting))
		} else if mode == .retry {
			printDebugInformation(toConsole: String(localized: .IRC.miscellaneousMessagesRelatedRetrying))
		}
		if case let .webSocket(options) = socketConfig.transport {
			printDebugInformation(toConsole: String(localized: .IRC.connectingViaWebSocket(WebSocketAddress.displayURL(
				host: socketConfig.serverAddress,
				port: socketConfig.serverPort,
				secured: socketConfig.connectionPrefersSecuredConnection,
				path: options.path
			))))
			return
		}
		printDebugInformation(toConsole: String(localized: .IRC.connectingToOnPort(
			socketConfig.serverAddress,
			String(socketConfig.serverPort)
		)))
	}

	/// The rest of `connect`, once the keychain has answered for the attempt.
	private func finishConnecting(_ attempt: ConnectAttempt, stored: KeychainSecrets) {
		guard canContinueConnecting else {
			cancelReconnect()
			disconnect()
			return
		}
		guard config == attempt.snapshot else {
			// Refresh the same attempt. Endpoint selection has already consumed
			// an explicit target or advanced the configured-server rotation.
			startup.credentialTask = nil
			connectionState.cancelPreparation()
			repeatAttempt(attempt)
			return
		}
		var edits = attempt.snapshot.pendingKeychainEdits
		for conversationConfig in attempt.conversationConfigs {
			edits.merge(conversationConfig.pendingKeychainEdits) { _, newest in newest }
		}
		if let selectedServer = attempt.selectedServer {
			edits[selectedServer.keychainItem] = selectedServer.pendingServerPassword
		}
		if let error = KeychainReadError(stored, applying: edits) {
			stop(attempt, because: error)
			return
		}
		sessionCredentials.install(stored, items: attempt.items, applying: edits)
		var socketConfig = attempt.socketConfig
		/* An explicit endpoint that is not one of the configured servers
		 never receives the account password, over SASL or to services. */
		if attempt.requestedEndpoint != nil, endpoints.current == nil {
			sessionCredentials.withholdsAccountCredentials = true
			printDebugInformation(
				toConsole: ConnectionSafetyStrings.Credentials.withheldFromUnconfiguredHost(
					socketConfig.serverAddress
				)
			)
		}
		socketConfig.proxyPassword = attempt.snapshot.pendingProxyPassword.value(
			orStored: sessionCredentials.password(for: attempt.snapshot.proxyPasswordKeychainItem)
		)
		let connection = Connection(config: socketConfig, onSession: self)
		socket = connection
		startup.credentialTask = nil
		connectionState.finishPreparation()
		connection.open()
	}

	/// Connects again to the endpoint `attempt` chose, without moving on to the
	/// next configured server.
	private func repeatAttempt(_ attempt: ConnectAttempt) {
		endpoints.pending = attempt.requestedEndpoint
		connect(
			attempt.mode,
			bypassProxy: attempt.bypassProxy,
			allowsLegacyCipherSuites: attempt.socketConfig.allowsLegacyCipherSuites,
			retryingServerIdentifier: attempt.selectedServer?.uniqueIdentifier
		)
	}

	/** Ends an attempt whose secrets could not be read, before anything reaches
	 the server, and offers to try again.

	 Connecting without them would sign in as somebody unauthenticated, or join
	 a channel without its key. Nothing reconnects by itself: the keychain stays
	 locked until the user does something about it. The question is asked after
	 the disconnect, because it belongs to the session as it then stands. */
	private func stop(_ attempt: ConnectAttempt, because error: KeychainReadError) {
		cancelReconnect()
		disconnect()
		let reason = String(localized: .KeychainCredentials.keychainReadFailedConnectBody(
			networkNameAlt, error.localizedDescription
		))
		printDebugInformation(toConsole: reason)
		requestAnswer(
			error.alert(body: reason),
			boundToConnection: false,
			isCurrent: { $0.connectionState.canConnect },
			unattended: .alternate,
			revealsMainWindow: false,
			answer: { session, answer in
				guard answer.response == .default else { return }
				session.repeatAttempt(attempt)
			}
		)
	}

	func takeConnectionEndpoint(retryingServerIdentifier: String? = nil) -> ConnectionConfig? {
		let servers = config.serverList
		guard servers.isEmpty == false else {
			printDebugInformation(toConsole: String(localized: .IRC.thereAreNoServersConfigured))
			return nil
		}
		let target = endpoints.take(from: servers, retrying: retryingServerIdentifier)
		let host = target.host
		var port = target.port
		var secured = target.secured
		var transport = target.transport
		let enforcement = environment.services.stsPolicies.enforcement(forHost: host)
		switch enforcement {
		case let .port(enforcedPort):
			/* A secure WebSocket already is what the policy asks for, and the
			 policy's port is a TLS IRC port, not a WebSocket one: it keeps its
			 own port and only gains the trusted-certificate requirement. A
			 plain one moves to IRC over TLS on the policy's port. */
			if transport == .webSocket, secured {
				// Already encrypted.
			} else {
				if transport == .webSocket {
					printDebugInformation(toConsole: String(localized: .IRC.stsUpgradeChangesTransport(String(enforcedPort))))
					transport = .irc
				} else if enforcedPort != port || secured == false {
					printDebugInformation(toConsole: String(localized: .IRC.strictTransportSecurityPolicy(String(enforcedPort))))
				}
				port = enforcedPort
				secured = true
			}
		case .host:
			/* Learned over a WebSocket, the policy proves TLS but no port: each
			 entry keeps its own transport and port and gains TLS. */
			if secured == false {
				printDebugInformation(toConsole: String(localized: .IRC.strictTransportSecurityPolicy(String(port))))
				secured = true
			}
		case nil:
			break
		}
		var connectionConfig = ConnectionConfig()
		connectionConfig.serverAddress = host
		/* A stored entry can carry no port, which the connection host refuses. */
		connectionConfig.serverPort = port == 0 ? transport.defaultPort(secured: secured) : port
		connectionConfig.connectionPrefersSecuredConnection = secured
		connectionConfig.connectionRequiresTrustedCertificate = enforcement != nil || target.reason == .stsUpgrade
		if transport == .webSocket {
			connectionConfig.transport = .webSocket(WebSocketTransportOptions(
				path: target.webSocketPath,
				subprotocols: Self.webSocketOffer(primaryEncoding: effectivePrimaryEncoding)
			))
		}
		return connectionConfig
	}

	/** The subprotocols a WebSocket offers, most preferred first.

	 A server picks the first it supports. Text frames carry UTF-8 only, so a
	 session that speaks another encoding asks for binary frames first and
	 keeps its bytes intact on a server that has both. */
	static func webSocketOffer(primaryEncoding: String.Encoding) -> [WebSocketSubprotocol] {
		primaryEncoding == .utf8 ? [.text, .binary] : [.binary, .text]
	}

	/** Whether the session a follow-up endpoint replaces was meant to be encrypted.

	 A live socket answers for itself: it is encrypted, or it was opened to be.
	 With no socket, the server entry the session last connected to — or would
	 connect to first — stands in for it. */
	var sessionPrefersSecuredConnection: Bool {
		if let socket {
			return socket.isSecured || socket.config.connectionPrefersSecuredConnection
		}

		return (endpoints.current ?? config.serverList.first)?.prefersSecuredConnection ?? false
	}

	/// The endpoint `/conn host` connects to: the host on the standard port
	/// for the encryption the current session has.
	func connectCommandEndpoint(host: String) -> PendingIRCEndpoint {
		let secured = sessionPrefersSecuredConnection
		let current = endpoints.current ?? config.serverList.first
		let transport: ServerTransport = if let socket {
			if case .webSocket = socket.config.transport {
				.webSocket
			} else {
				.irc
			}
		} else {
			current?.transport ?? .irc
		}
		/* A path can carry a gateway token in its query, so only a host the
		 server list names gets a path with one: that entry's own. Any other
		 host keeps the current path without its query. */
		let path: String = if let configured = config.serverList.first(where: {
			$0.transport == .webSocket && $0.serverAddress.caseInsensitiveCompare(host) == .orderedSame
		}) {
			configured.webSocketPath
		} else if case let .webSocket(options)? = socket?.config.transport {
			Self.pathWithoutQuery(options.path)
		} else {
			Self.pathWithoutQuery(current?.webSocketPath ?? "/")
		}

		return PendingIRCEndpoint(
			host: host,
			port: transport.defaultPort(secured: secured),
			secured: secured,
			origin: endpoints.current,
			reason: .userCommand,
			transport: transport,
			webSocketPath: path
		)
	}

	private static func pathWithoutQuery(_ path: String) -> String {
		path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
	}
}

/// One `connect` call's choices, carried across the keychain read.
private struct ConnectAttempt {
	let snapshot: ServerConfig
	let requestedEndpoint: PendingIRCEndpoint?
	let selectedServer: ServerEndpoint?
	let conversationConfigs: [ConversationConfig]
	let items: [KeychainItem]
	let socketConfig: ConnectionConfig
	let mode: SessionConnectMode
	let bypassProxy: Bool
}
