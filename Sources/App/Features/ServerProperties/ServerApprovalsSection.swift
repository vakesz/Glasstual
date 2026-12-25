// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** What the user approved for the servers in this network's list, and the one
 place to take it back.

 Forgetting is immediate rather than part of the sheet's edits: an approval is
 not configuration, and a sheet that is cancelled must not bring it back. */
struct ServerApprovalsSection: View {
	/// One server that has an approval.
	struct Entry: Identifiable, Equatable {
		let id: String
		let host: String
		let port: UInt16
		let approval: ServerApproval
	}

	let servers: [ServerEndpoint]
	let store: ServerApprovalStore

	/// The approvals of `servers`, in list order, each address once.
	static func entries(for servers: [ServerEndpoint], in store: ServerApprovalStore) -> [Entry] {
		var listed: Set<String> = []
		return servers.compactMap { server in
			let key = ServerApprovalStore.key(forHost: server.serverAddress, port: server.serverPort)
			guard let approval = store.approval(forHost: server.serverAddress, port: server.serverPort),
			      listed.insert(key).inserted
			else { return nil }
			return Entry(id: key, host: server.serverAddress, port: server.serverPort, approval: approval)
		}
	}

	var body: some View {
		let entries = Self.entries(for: servers, in: store)
		Section {
			if entries.isEmpty {
				Text(.ServerApprovals.savedApprovalsEmpty)
					.foregroundStyle(.secondary)
			}
			ForEach(entries) { entry in
				LabeledContent {
					Button(.ServerApprovals.forgetApproval, role: .destructive) {
						store.forget(host: entry.host, port: entry.port)
					}
					.accessibilityLabel(.ServerApprovals.forgetApprovalFor(entry.id))
				} label: {
					Text(verbatim: entry.id)
					if entry.approval.certificateFingerprint != nil {
						Text(.ServerApprovals.approvedCertificate)
					}
					if entry.approval.allowsLegacyCipherSuites {
						Text(.ServerApprovals.approvedLegacyCiphers)
					}
				}
			}
		} header: {
			Text(.ServerApprovals.savedApprovalsTitle)
		} footer: {
			if entries.isEmpty == false {
				Text(.ServerApprovals.savedApprovalsHelp)
			}
		}
	}
}
