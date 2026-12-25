// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

// MARK: - Payloads

/// What each mechanism answers to the server's `AUTHENTICATE` messages.
extension ServerSession {
	func receiveSASLAuthenticatePayload(_ payload: String) {
		guard sasl.isNegotiating else {
			return
		}

		/* The server answered, so this round is over and the next one starts:
		 the clock is what bounds the wait for the server's next word, not the
		 exchange as a whole. A 400-byte continuation is the same round still
		 arriving, and re-arming for it is right too — the payload is not
		 complete until the short chunk that ends it lands. */
		startSASLTimeoutTimer()

		let chunk = payload == "+" ? "" : payload
		let assembled = (sasl.exchange?.incomingPayload ?? "") + chunk

		guard assembled.utf16.count <= SASLPolicy.maximumPayloadLength else {
			abortSASLNegotiation(reason: String(localized: .IRC.saslAuthenticationFailedTheServerSent))
			return
		}

		guard chunk.count != 400 else {
			sasl.exchange?.incomingPayload = assembled
			return
		}

		sasl.exchange?.incomingPayload = nil
		answerSASLChallenge(assembled)
	}

	private func answerSASLChallenge(_ serverData: String) {
		guard let exchange = sasl.exchange else { return }
		switch exchange.mechanism {
		case .plain: answerSASLPlain(serverData)
		case .external: sendCapabilityAuthenticate("+")
		case .scramSHA512, .scramSHA256: answerSASLScram(serverData, in: exchange)
		case .ecdsaNIST256PChallenge: answerSASLECDSA(serverData, in: exchange)
		case .oauthBearer: answerSASLOAuthBearer(serverData, in: exchange)
		}
	}

	func sendCapabilityAuthenticate(_ data: String) {
		guard isConnected, data.isEmpty == false else { return }
		send(.authenticate, arguments: [data])
	}

	private func sendSASLPayloadInChunks(_ payload: String) {
		for chunk in SASLPolicy.wireChunks(for: payload) {
			sendCapabilityAuthenticate(chunk)
		}
	}

	private func sendSASLPayloadInChunks(_ payload: Data) {
		for chunk in SASLPolicy.wireChunks(for: payload) {
			sendCapabilityAuthenticate(chunk)
		}
	}
}

// MARK: - Mechanisms that send the credential

extension ServerSession {
	private func answerSASLPlain(_ serverData: String) {
		guard permitsCredentialsInClear else {
			holdSASLCredentialForConsent(serverData: serverData)
			return
		}
		let username = config.username.nonEmpty ?? config.nickname
		let password = sessionNicknamePassword ?? ""
		/* PLAIN is three fields separated by U+0000. A field that contains
		 one splits somewhere else on the server, which either authenticates
		 as a name the user did not type or sends the tail of the password
		 as a separate field. Neither is a login worth attempting. */
		guard username.contains("\0") == false, password.contains("\0") == false else {
			abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.credentialsContainNullCharacter)
			return
		}
		sendSASLPayloadInChunks("\(username)\0\(username)\0\(password)")
	}

	/** `PLAIN` and `OAUTHBEARER` put the credential itself on the wire, so when
	 the connection cannot vouch for the server they wait for the user. The
	 server has asked for the payload and the exchange's own timer bounds the
	 wait; an answer that comes after SASL has ended, or after it moved on to
	 another mechanism, sends nothing. */
	private func holdSASLCredentialForConsent(serverData: String) {
		let mechanism = sasl.exchange?.mechanism
		guard mayAskToSendCredentials else {
			abortSASLNegotiation(reason: isSecured
				? ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate
				: ConnectionSafetyStrings.Credentials.withheldOverPlaintext)
			return
		}
		sessionCredentials.reportedWithheldCredentials = true
		askToSendCredentials(sent: { session in
			guard session.sasl.isNegotiating, session.sasl.exchange?.mechanism == mechanism else { return }
			session.answerSASLChallenge(serverData)
		}, declined: { session in
			session.abortSASLNegotiation(reason: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
		})
	}

	/** OAUTHBEARER (RFC 7628): the token goes out once, over TLS only. A server
	 that refuses it answers with a JSON error, which the client acknowledges
	 with a lone `%x01`; the 904 that follows moves on to the next mechanism. */
	private func answerSASLOAuthBearer(_ serverData: String, in exchange: SASLExchange) {
		switch exchange.proof {
		case .none, .scram, .ecdsa:
			sendSASLBearerToken(serverData: serverData)
		case .oauth(.sentInitialResponse):
			guard serverData.isEmpty == false else {
				abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
				return
			}
			sasl.exchange?.proof = .oauth(.acknowledgedError(OAuthBearerClient.failure(fromServerPayload: serverData)))
			sendSASLPayloadInChunks(OAuthBearerClient.errorAcknowledgement)
		case .oauth(.acknowledgedError):
			abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
		}
	}

	private func sendSASLBearerToken(serverData: String) {
		switch saslAvailability(of: .oauthBearer) {
		case .usable:
			break
		case .needsConsent:
			holdSASLCredentialForConsent(serverData: serverData)
			return
		case .unavailable(.requiresTLS):
			abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.oauthRequiresTLS)
			return
		case .unavailable:
			abortSASLNegotiation(reason: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
			return
		}
		guard let socket, let token = sessionSASLBearerToken,
		      let response = try? OAuthBearerClient.initialResponse(
		      	token: token,
		      	host: socket.config.serverAddress,
		      	port: socket.config.serverPort
		      )
		else {
			abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
			return
		}
		sasl.exchange?.proof = .oauth(.sentInitialResponse)
		sendSASLPayloadInChunks(response)
	}

	/// Says why the server refused the token, once its 904 has arrived.
	func reportOAuthBearerRejection() {
		guard case let .oauth(.acknowledgedError(failure)) = sasl.exchange?.proof else { return }
		let status = failure.map { String(ControlCharacterDisposition.singleLine($0.status).prefix(64)) }
		if let status, status.isEmpty == false {
			printDebugInformation(toConsole: ConnectionSafetyStrings.SASL.oauthTokenRejected(status: status))
		} else {
			printDebugInformation(toConsole: ConnectionSafetyStrings.SASL.oauthTokenRejectedWithoutStatus)
		}
	}
}

// MARK: - Mechanisms that prove the credential

extension ServerSession {
	private func answerSASLECDSA(_ serverData: String, in exchange: SASLExchange) {
		switch exchange.proof {
		case .none, .scram, .oauth:
			guard let key = saslSigningKey else {
				abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.ecdsaKeyUnavailable)
				return
			}
			let client = ECDSAChallengeClient(
				privateKey: key,
				authorizationIdentity: config.username.nonEmpty ?? config.nickname
			)
			sasl.exchange?.proof = .ecdsa(.sentIdentity(client))
			sendSASLPayloadInChunks(client.identityPayload)
		case let .ecdsa(.sentIdentity(client)):
			do {
				let response = try client.response(forEncodedChallenge: serverData)
				sasl.exchange?.proof = .ecdsa(.answered)
				sendSASLPayloadInChunks(response)
			} catch {
				abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.ecdsaChallengeInvalid)
			}
		case .ecdsa(.answered):
			// The signature is the last message; another challenge is not part of the exchange.
			abortSASLNegotiation(reason: ConnectionSafetyStrings.SASL.ecdsaChallengeInvalid)
		}
	}

	private func answerSASLScram(_ serverData: String, in exchange: SASLExchange) {
		guard sasl.scramTask == nil else {
			abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer))
			return
		}

		guard let scram = exchange.scramClient else {
			guard let hash = SCRAMHash(mechanism: exchange.mechanism) else {
				abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer))
				return
			}
			let username = config.username.nonEmpty ?? config.nickname
			let scram = SCRAMClient(hash: hash, username: username, password: sessionNicknamePassword ?? "")
			sasl.exchange?.proof = .scram(scram)
			sendSASLPayloadInChunks(scram.clientFirstMessage)
			return
		}

		guard let decoded = Data(base64Encoded: serverData),
		      let message = String(data: decoded, encoding: .utf8)
		else {
			abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer))
			return
		}

		if scram.state == .sentClientFinal {
			do {
				try scram.verifyServerFinalMessage(message)
				sendCapabilityAuthenticate("+")
			} catch {
				abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailed(error.localizedDescription)))
			}

			return
		}

		deriveSASLScramProof(with: scram, forServerFirstMessage: message)
	}

	/// The exchange stays on the main actor; only the PBKDF2 derivation leaves
	/// it, inside `SCRAMClient.pbkdf2Offloaded`.
	private func deriveSASLScramProof(with scram: SCRAMClient, forServerFirstMessage message: String) {
		sasl.scramTask = Task { [weak self, weak connection = socket] in
			defer {
				if self?.sasl.exchange?.scramClient === scram {
					self?.sasl.scramTask = nil
				}
			}
			guard !Task.isCancelled, let connection,
			      self?.socket === connection, self?.sasl.exchange?.scramClient === scram,
			      self?.isConnected == true, self?.isTerminating == false else { return }

			do {
				let final = try await scram.clientFinalMessage(forServerFirstMessage: message)
				guard !Task.isCancelled, let self, expectsSASLScramProof(of: scram, on: connection) else { return }
				sendSASLPayloadInChunks(final)
			} catch {
				guard !Task.isCancelled, let self, expectsSASLScramProof(of: scram, on: connection) else { return }
				abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailed(error.localizedDescription)))
			}
		}
	}

	/// Whether the connection and the exchange a derivation started for are
	/// still the ones the session is running.
	private func expectsSASLScramProof(of scram: SCRAMClient, on connection: Connection) -> Bool {
		socket === connection && sasl.exchange?.scramClient === scram && sasl.isNegotiating
			&& isConnected && !isQuitting && !isDisconnecting && !isTerminating
	}

	/** SCRAM only buys mutual authentication if the session verified the
	 server's final message. A server that jumps straight to 900/903 without one
	 has proved nothing, so its success must not be believed.

	 The question only exists during a SCRAM exchange. Once SASL has finished,
	 a 900 is the answer to something else — a NickServ `IDENTIFY` after a
	 failed login, say — and is not turned away. */
	func scramMutualAuthenticationIsSatisfied() -> Bool {
		guard isCapabilityEnabled(.isIdentifiedWithSASL) == false,
		      sasl.isNegotiating, let exchange = sasl.exchange,
		      exchange.mechanism.credential == .passwordProof
		else {
			return true
		}

		return exchange.scramClient?.state == .authenticated
	}

	/// Ends SASL after a success numeric that the SCRAM exchange did not back up.
	func abortUnverifiedSASLSuccess() {
		abortSASLNegotiation(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServerDidNot))
	}
}
