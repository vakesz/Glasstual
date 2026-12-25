// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** Where an upload goes and who it signs in as, as the reader confirms it.

 It is read again before every file is sent, and a file goes only while the two
 are equal, so nothing reaches a host or an account the reader did not see. */
nonisolated struct FileUploadDestination: Sendable, Equatable {
	enum Account: Sendable, Equatable {
		case password(name: String)
		case token(name: String)

		var name: String {
			switch self {
			case let .password(name), let .token(name): name
			}
		}
	}

	/// How far the chat connection, which named the address, can be relied on.
	enum ChatSecurity: Sendable, Equatable {
		case plaintext
		/// Encrypted, but nobody checked who is at the other end.
		case unverified
		case verified
	}

	let address: FileHostAddress
	/// The host the chat connection is open to, in lower case.
	let chatHost: String
	let chatSecurity: ChatSecurity
	/// The account the file host is signed in to, or nil when it is given none.
	let account: Account?

	/// Whether the files go to another host than the messages do.
	var isOtherHost: Bool {
		address.host != chatHost
	}
}

@MainActor
extension FileUploadDestination {
	/// Where `session` uploads now, or nil when its server takes no files.
	init?(session: ServerSession) {
		guard session.isLoggedIn, let address = session.supportInfo.fileHost else { return nil }

		self.address = address
		chatHost = session.fileUploadChatHost
		chatSecurity = session.fileUploadChatSecurity
		account = switch FileUploadCredential(session: session, address: address) {
		case let .password(username, _): .password(name: username)
		case .bearerToken: .token(name: session.signedInAccount ?? session.sasl.disclosedSecret?.username ?? "")
		case nil: nil
		}
	}

	/// Where an upload started in `item` goes, or nil when none can be: only a
	/// channel or a conversation with a person takes a link from one.
	init?(item: ChatItem?) {
		guard let conversation = item as? Conversation, let session = conversation.associatedSession else { return nil }
		switch conversation.type {
		case .channel, .direct: self.init(session: session)
		case .console, .directChat: return nil
		}
	}
}

extension ServerSession {
	/// The host this connection is open to, as a file host's name is compared with it.
	var fileUploadChatHost: String {
		(socket?.config.serverAddress ?? "").lowercased()
	}

	var fileUploadChatSecurity: FileUploadDestination.ChatSecurity {
		guard isSecured else { return .plaintext }
		return switch socket?.certificateAssurance {
		case .validated, .acceptedByUser: .verified
		case .unverified, nil: .unverified
		}
	}
}
