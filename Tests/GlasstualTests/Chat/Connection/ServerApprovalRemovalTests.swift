// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What the user approved for a server goes when the server does.
@MainActor
@Suite("Server approval removal")
struct ServerApprovalRemovalTests {
	private let fixture = ChatEnvironmentFixture()

	/// A network listing `hosts` on port 6697, each with a stored approval.
	private func network(listing hosts: [String]) -> ServerSession {
		var config = ServerConfig()
		config.serverList = hosts.map {
			ServerEndpoint(serverAddress: $0, serverPort: 6697, prefersSecuredConnection: true)
		}
		for host in hosts {
			fixture.serverApprovals.allowLegacyCipherSuites(forHost: host, port: 6697)
		}
		return fixture.chatSession.createSession(with: config)
	}

	private func isApproved(_ host: String) -> Bool {
		fixture.serverApprovals.approval(forHost: host, port: 6697) != nil
	}

	@Test("Deleting a server from the list forgets its approval and no other")
	func deletedEntry() {
		let session = network(listing: ["one.example.org", "two.example.org"])
		var edited = session.config
		edited.serverList.removeFirst()

		session.updateConfig(edited)

		#expect(isApproved("one.example.org") == false)
		#expect(isApproved("two.example.org"))
	}

	@Test("A settings transfer keeps the approvals of the servers it leaves out")
	func transferKeepsApprovals() {
		let session = network(listing: ["one.example.org", "two.example.org"])
		var transferred = session.config
		transferred.serverList.removeFirst()

		session.updateConfig(transferred, for: .transfer)

		#expect(isApproved("one.example.org"))
	}

	@Test("An approval stays while another network lists the server")
	func sharedServer() {
		let session = network(listing: ["one.example.org"])
		let other = network(listing: ["ONE.example.org."])

		fixture.chatSession.destroySession(session)
		#expect(isApproved("one.example.org"))

		fixture.chatSession.destroySession(other)
		#expect(isApproved("one.example.org") == false)
	}

	@Test("Deleting a network keeps its approvals only when its local data stays", arguments: [false, true])
	func deletedNetwork(preservingLocalData: Bool) {
		let session = network(listing: ["one.example.org"])

		fixture.chatSession.destroySession(session, preservingLocalData: preservingLocalData)

		#expect(isApproved("one.example.org") == preservingLocalData)
	}
}
