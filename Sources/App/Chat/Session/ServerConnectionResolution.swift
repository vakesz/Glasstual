// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

/// The response to adding channels to an existing connection.
enum ServerConnectionMergeChoice: Sendable {
	case useExisting
	case createNew
	case cancel
}

/// Reuses a compatible session or creates one through the supplied handler.
@MainActor
enum ServerConnectionResolution {
	/// Reads the current session directory again after asynchronous confirmation.
	static func resolve(
		using request: ServerConnectionRequest,
		sessions: @MainActor () -> [ServerSession],
		confirmMerge: @MainActor (ServerSession, ServerConnectionRequest) async -> ServerConnectionMergeChoice,
		mergeConnection: @MainActor (ServerConnectionRequest, ServerSession) -> Void = merge,
		createConnection: @MainActor (ServerConnectionRequest) -> Void
	) async {
		guard !Task.isCancelled else { return }
		var existingSession: ServerSession?
		if request.options.mergeConnectionIfPossible {
			for candidate in sessions()
				where await credentialsAllowReuse(candidate, for: request)
			{
				existingSession = candidate
				break
			}
		}
		guard !Task.isCancelled else { return }

		// Only opening a conversation requires confirmation. A server-only link selects its session.
		if let matchedSession = existingSession, request.opensConversation {
			let startupIdentifier = matchedSession.startup.identifier
			let connection = matchedSession.socket?.uniqueIdentifier
			let choice = await confirmMerge(matchedSession, request)
			guard !Task.isCancelled else { return }
			switch choice {
			case .cancel: return
			case .createNew:
				createConnection(request)
				return
			case .useExisting: break
			}
			let stillMatches = await credentialsAllowReuse(matchedSession, for: request)
			guard !Task.isCancelled, !matchedSession.isTerminating,
			      matchedSession.startup.identifier == startupIdentifier,
			      matchedSession.socket?.uniqueIdentifier == connection,
			      stillMatches,
			      sessions().contains(where: { $0 === matchedSession })
			else { return }
		}

		if let existingSession {
			guard sessions().contains(where: { $0 === existingSession }), canReuse(existingSession, for: request) else { return }
			mergeConnection(request, existingSession)
		} else {
			createConnection(request)
		}
	}

	static func canReuse(_ session: ServerSession, for request: ServerConnectionRequest) -> Bool {
		let config = session.config
		guard !session.isTerminating, config.serverAddress?.caseInsensitiveCompare(request.serverAddress) == .orderedSame,
		      config.serverPort == request.serverPort,
		      config.prefersSecuredConnection == request.connectSecurely,
		      config.serverTransport == request.transport,
		      request.transport == .irc || config.serverList.first?.webSocketPath == request.webSocketPath,
		      config.cipherSuites == .system,
		      request.connectSecurely == false || config.validateServerCertificateChain
		else { return false }
		// A live connection can still be using the endpoint from before an edit.
		if let socket = session.socket {
			guard socket.config.serverAddress.caseInsensitiveCompare(request.serverAddress) == .orderedSame,
			      socket.config.serverPort == request.serverPort,
			      socket.config.connectionPrefersSecuredConnection == request.connectSecurely,
			      socket.config.cipherSuites == .system,
			      request.connectSecurely == false || socket.config.connectionShouldValidateCertificateChain
			else { return false }
		}
		return true
	}

	private static func credentialsAllowReuse(
		_ session: ServerSession,
		for request: ServerConnectionRequest
	) async -> Bool {
		guard canReuse(session, for: request) else { return false }
		guard let password = request.serverPassword else { return true }
		guard let server = session.config.serverList.first else { return false }
		let stored = await session.sessionCredentials.load([server.keychainItem])
		guard !Task.isCancelled, !session.isTerminating,
		      session.config.serverList.first == server, canReuse(session, for: request) else { return false }
		/* A password that could not be read cannot be confirmed to be the same.
		 It resolves to nil here, which no requested password equals. */
		return server.pendingServerPassword.value(orStored: stored.values[server.keychainItem]) == password
	}

	private static func merge(_ request: ServerConnectionRequest, into session: ServerSession) {
		var opened: Conversation?
		for (index, name) in request.channels.enumerated() {
			let key = index == 0 ? request.channelKey : nil
			guard let channel = channel(named: name, key: key, on: session) else { continue }
			opened = opened ?? channel
			if request.options.connectWhenCreated {
				session.join(channel, password: key)
			}
		}
		if let nickname = request.nickname {
			opened = opened ?? session.findConversationOrCreate(nickname, isDirect: true)
		}

		session.chatSession?.save()
		if request.options.selectFirstChannelAdded, let opened {
			session.output?.select(opened)
		} else if request.opensConversation == false {
			/* A link to the server alone opens that server. */
			session.output?.select(session)
		}
		/* An offline server joins its channels once it is connected. */
		if request.options.connectWhenCreated, request.opensConversation,
		   !session.isLoggedIn, !session.isConnecting, !session.isConnected
		{
			session.connect()
		}
	}

	/// The channel to open. `key` is stored only with a channel this adds: one
	/// that exists keeps the key the reader gave it.
	private static func channel(named name: String, key: String?, on session: ServerSession) -> Conversation? {
		if let existing = session.findConversation(name) {
			return existing
		}
		let channel = session.findConversationOrCreate(name, isDirect: false)
		if let key, let channel {
			var config = channel.config
			config.pendingSecretKey = .set(key)
			channel.updateConfig(config)
		}
		return channel
	}
}

extension ChatSession {
	func createSession(for request: ServerConnectionRequest) {
		var config = ServerConfig()
		config.connectionName = request.serverAddress

		var server = ServerEndpoint(
			serverAddress: request.serverAddress,
			serverPort: request.serverPort,
			prefersSecuredConnection: request.connectSecurely,
			transport: request.transport,
			webSocketPath: request.webSocketPath
		)
		server.pendingServerPassword = PendingKeychainSecret(request.serverPassword)
		config.serverList = [server]
		config.conversationList = request.channels.map(ConversationConfig.seed(withName:))
		if let key = request.channelKey, config.conversationList.isEmpty == false {
			config.conversationList[0].pendingSecretKey = .set(key)
		}

		let session = createSession(with: config)
		if let nickname = request.nickname {
			_ = createDirectConversation(nickname, on: session)
		}
		save()

		if request.options.connectWhenCreated {
			session.connect()
		}
		if request.options.selectFirstChannelAdded {
			if request.opensConversation {
				session.selectFirstConversation()
			} else {
				session.output?.select(session)
			}
		}
	}
}
