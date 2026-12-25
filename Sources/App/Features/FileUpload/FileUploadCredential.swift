// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** What an upload signs in to the file host with: what this connection already
 gave the server when it signed in, and nothing else.

 It is read when a file is about to be sent and kept nowhere. */
nonisolated enum FileUploadCredential: Sendable, Equatable {
	case password(username: String, password: String)
	case bearerToken(String)

	/// The value of the `Authorization` header, or nil when the credential
	/// cannot be written in one without changing its meaning.
	var headerValue: String? {
		switch self {
		case let .password(username, password):
			/* A colon ends the user name (RFC 7617), and neither part may hold a
			 control character. */
			guard username.isEmpty == false, username.contains(":") == false,
			      Self.holdsControlCharacter(username) == false, Self.holdsControlCharacter(password) == false
			else { return nil }
			return "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
		case let .bearerToken(token):
			guard Self.isBearerToken(token) else { return nil }
			return "Bearer " + token
		}
	}

	private static func holdsControlCharacter(_ text: String) -> Bool {
		text.unicodeScalars.contains { $0.properties.generalCategory == .control }
	}

	/// `b64token` of RFC 6750. Anything else could end the header early.
	private static func isBearerToken(_ token: String) -> Bool {
		let body = token.utf8.reversed().drop { $0 == UInt8(ascii: "=") }
		return body.isEmpty == false && body.allSatisfy { byte in
			switch byte {
			case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
			     UInt8(ascii: "0") ... UInt8(ascii: "9"):
				true
			default:
				"-._~+/".utf8.contains(byte)
			}
		}
	}
}

extension FileUploadCredential {
	init?(_ secret: SASLDisclosedSecret) {
		let credential: Self = switch secret {
		case let .password(username, password): .password(username: username, password: password)
		case let .bearerToken(token, _): .bearerToken(token)
		}
		guard credential.headerValue != nil else { return nil }
		self = credential
	}

	/** The credential `session` signed in with, for an upload to `address`, or
	 nil when it has none to give.

	 One signed in with a server password, by a proof, or by the server itself,
	 has none. Whether the secret may be sent is asked again, because the reader
	 can withdraw it while the connection is open.

	 Where nobody checked who the chat server is, whoever answers as it also
	 names the address. The reader allowed that server the secret, and not a
	 host it points to. */
	@MainActor
	init?(session: ServerSession, address: FileHostAddress) {
		guard session.isLoggedIn, session.isCapabilityEnabled(.isIdentifiedWithSASL),
		      session.withholdsAccountCredentials == false, session.sasl.isNegotiating == false,
		      let mechanism = session.sasl.lastAuthenticatedMechanism,
		      session.saslAvailability(of: mechanism) == .usable,
		      session.fileUploadChatSecurity != .unverified || address.host == session.fileUploadChatHost,
		      let secret = session.sasl.disclosedSecret
		else { return nil }

		self.init(secret)
	}
}
