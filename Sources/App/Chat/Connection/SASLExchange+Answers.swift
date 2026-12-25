// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// What the session does about one complete server message.
enum SASLAnswer {
	/// Sent in chunks; an empty one goes out as `+`.
	case send(Data)
	/// The credential itself is due, and the user has to allow it first.
	case holdForConsent
	/// The proof takes a key derivation that must not block the main actor.
	case deriveProof(SCRAMClient, serverFirstMessage: String)
	case abort(reason: String)
}

/// Makes the client of a SCRAM exchange from its hash, username and password.
typealias SCRAMClientFactory = @MainActor (_ hash: SCRAMHash, _ username: String, _ password: String) -> SCRAMClient

/// What each mechanism answers to the server's `AUTHENTICATE` messages.
extension SASLExchange {
	mutating func answer(
		to serverData: String,
		with host: any SASLCredentialHost,
		makeSCRAMClient: SCRAMClientFactory
	) -> SASLAnswer {
		switch mechanism {
		case .plain: answerPlain(with: host)
		case .external: .send(Data())
		case .scramSHA512, .scramSHA256: answerSCRAM(serverData, with: host, makeSCRAMClient: makeSCRAMClient)
		case .ecdsaNIST256PChallenge: answerECDSA(serverData, with: host)
		case .oauthBearer: answerOAuthBearer(serverData, with: host)
		}
	}

	/// The name the mechanisms that carry one sign in with.
	private static func username(from host: any SASLCredentialHost) -> String {
		host.config.username.nonEmpty ?? host.config.nickname
	}
}

// MARK: - Mechanisms that send the credential

private extension SASLExchange {
	func answerPlain(with host: any SASLCredentialHost) -> SASLAnswer {
		let transport = host.saslTransportAssurance
		switch SASLPolicy.clearCredentialAvailability(over: transport) {
		case .usable:
			break
		case .needsConsent:
			return .holdForConsent
		case .unavailable:
			if case .plaintext = transport {
				return .abort(reason: ConnectionSafetyStrings.Credentials.withheldOverPlaintext)
			}
			return .abort(reason: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
		}
		let username = Self.username(from: host)
		let password = host.sessionNicknamePassword ?? ""
		/* PLAIN is three fields separated by U+0000. A field that contains
		 one splits somewhere else on the server, which either authenticates
		 as a name the user did not type or sends the tail of the password
		 as a separate field. Neither is a login worth attempting. */
		guard username.contains("\0") == false, password.contains("\0") == false else {
			return .abort(reason: ConnectionSafetyStrings.SASL.credentialsContainNullCharacter)
		}
		return .send(Data("\(username)\0\(username)\0\(password)".utf8))
	}

	/** OAUTHBEARER (RFC 7628): the token goes out once, over TLS only. A server
	 that refuses it answers with a JSON error, which the client acknowledges
	 with a lone `%x01`; the 904 that follows moves on to the next mechanism. */
	mutating func answerOAuthBearer(_ serverData: String, with host: any SASLCredentialHost) -> SASLAnswer {
		switch proof {
		case .none, .scram, .ecdsa:
			return sendBearerToken(with: host)
		case .oauth(.sentInitialResponse):
			guard serverData.isEmpty == false else {
				return .abort(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
			}
			proof = .oauth(.acknowledgedError(OAuthBearerClient.failure(fromServerPayload: serverData)))
			return .send(OAuthBearerClient.errorAcknowledgement)
		case .oauth(.acknowledgedError):
			return .abort(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
		}
	}

	mutating func sendBearerToken(with host: any SASLCredentialHost) -> SASLAnswer {
		switch host.saslAvailability(of: .oauthBearer) {
		case .usable:
			break
		case .needsConsent:
			return .holdForConsent
		case .unavailable(.requiresTLS):
			return .abort(reason: ConnectionSafetyStrings.SASL.oauthRequiresTLS)
		case .unavailable:
			return .abort(reason: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)
		}
		guard let socket = host.socket, let token = host.sessionSASLBearerToken,
		      let response = try? OAuthBearerClient.initialResponse(
		      	token: token,
		      	host: socket.config.serverAddress,
		      	port: socket.config.serverPort
		      )
		else {
			return .abort(reason: ConnectionSafetyStrings.SASL.oauthExchangeInvalid)
		}
		proof = .oauth(.sentInitialResponse)
		return .send(response)
	}
}

// MARK: - Mechanisms that prove the credential

private extension SASLExchange {
	mutating func answerECDSA(_ serverData: String, with host: any SASLCredentialHost) -> SASLAnswer {
		switch proof {
		case .none, .scram, .oauth:
			guard let key = host.saslSigningKey else {
				return .abort(reason: ConnectionSafetyStrings.SASL.ecdsaKeyUnavailable)
			}
			let client = ECDSAChallengeClient(privateKey: key, authorizationIdentity: Self.username(from: host))
			proof = .ecdsa(.sentIdentity(client))
			return .send(client.identityPayload)
		case let .ecdsa(.sentIdentity(client)):
			guard let response = try? client.response(forEncodedChallenge: serverData) else {
				return .abort(reason: ConnectionSafetyStrings.SASL.ecdsaChallengeInvalid)
			}
			proof = .ecdsa(.answered)
			return .send(response)
		case .ecdsa(.answered):
			// The signature is the last message; another challenge is not part of the exchange.
			return .abort(reason: ConnectionSafetyStrings.SASL.ecdsaChallengeInvalid)
		}
	}

	mutating func answerSCRAM(
		_ serverData: String,
		with host: any SASLCredentialHost,
		makeSCRAMClient: SCRAMClientFactory
	) -> SASLAnswer {
		guard let client = scramClient else {
			guard let hash = SCRAMHash(mechanism: mechanism) else {
				return .abort(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer))
			}
			let client = makeSCRAMClient(hash, Self.username(from: host), host.sessionNicknamePassword ?? "")
			proof = .scram(client)
			return .send(Data(client.clientFirstMessage.utf8))
		}

		guard let decoded = Data(base64Encoded: serverData),
		      let message = String(data: decoded, encoding: .utf8)
		else {
			return .abort(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer))
		}
		guard client.state == .sentClientFinal else {
			return .deriveProof(client, serverFirstMessage: message)
		}

		do {
			try client.verifyServerFinalMessage(message)
			return .send(Data())
		} catch {
			return .abort(reason: String(localized: .IRC.saslScramAuthenticationFailed(error.localizedDescription)))
		}
	}
}
