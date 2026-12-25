// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Observation

/// What the Known Certificates sheet lists: this user's certificate on each
/// network, and the certificates trusted for other people.
@MainActor
@Observable
final class DCCKnownCertificatesModel {
	struct Network: Equatable {
		let id: String
		let name: String
	}

	struct OwnCertificate: Identifiable, Equatable {
		let network: Network
		var fingerprint: DCCCertificateFingerprint?

		var id: String {
			network.id
		}
	}

	struct TrustedCertificate: Identifiable, Hashable {
		let network: String
		let networkName: String
		/// The key the store files the pin under.
		let nicknameKey: String
		let nickname: String
		let fingerprint: DCCCertificateFingerprint
		let firstTrusted: Date
		let lastSeen: Date

		var id: String {
			"\(network)\u{1F}\(nicknameKey)\u{1F}\(fingerprint.formatted)"
		}
	}

	private(set) var own: [OwnCertificate] = []
	private(set) var trusted: [TrustedCertificate] = []
	var selection: Set<TrustedCertificate.ID> = []
	var searchText = ""
	var failure: String?
	/// The network whose certificate the user asked to replace, while the
	/// confirmation is up.
	var pendingReplacement: OwnCertificate?
	var confirmsRemoveAll = false

	private let networks: [Network]
	private let identities: DCCLocalIdentityStore
	private let pins: DCCPeerCertificateStore

	init(networks: [Network], identities: DCCLocalIdentityStore, pins: DCCPeerCertificateStore) {
		self.networks = networks
		self.identities = identities
		self.pins = pins
	}

	/// The networks of `services`' chat session, and the stores its secure
	/// connections use.
	convenience init(services: ChatServices) {
		let networks = (services.chatSession?.sessions ?? []).map {
			Network(id: $0.config.uniqueIdentifier, name: $0.config.connectionName)
		}
		self.init(networks: networks, identities: services.dccIdentities, pins: services.dccPeerCertificates)
	}

	var visibleTrusted: [TrustedCertificate] {
		let query = searchText.trimmingCharacters(in: .whitespaces)
		guard query.isEmpty == false else { return trusted }
		return trusted.filter {
			$0.nickname.localizedCaseInsensitiveContains(query)
				|| $0.networkName.localizedCaseInsensitiveContains(query)
				|| $0.fingerprint.formatted.localizedCaseInsensitiveContains(query)
		}
	}

	func load() async {
		var own: [OwnCertificate] = []
		for network in networks {
			let identity = try? await identities.existingIdentity(forNetwork: network.id)
			own.append(OwnCertificate(network: network, fingerprint: identity?.fingerprint))
		}
		self.own = own

		let names = Dictionary(networks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
		trusted = await pins.all().flatMap { network, nicknames in
			nicknames.flatMap { key, pins in
				pins.map {
					TrustedCertificate(
						network: network, networkName: names[network] ?? network, nicknameKey: key,
						nickname: $0.nickname, fingerprint: $0.fingerprint,
						firstTrusted: $0.firstTrusted, lastSeen: $0.lastSeen
					)
				}
			}
		}
		.sorted { ($0.networkName, $0.nickname.lowercased()) < ($1.networkName, $1.nickname.lowercased()) }
		selection.formIntersection(trusted.map(\.id))
	}

	func copy(_ fingerprint: DCCCertificateFingerprint) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(fingerprint.formatted, forType: .string)
	}

	func replaceCertificate(of certificate: OwnCertificate) async {
		await perform { _ = try await identities.regenerate(forNetwork: certificate.network.id) }
	}

	func removeSelected() async {
		let removed = trusted.filter { selection.contains($0.id) }
		await perform {
			for certificate in removed {
				try await pins.remove(certificate.fingerprint, network: certificate.network, nicknameKey: certificate.nicknameKey)
			}
		}
	}

	func removeAll() async {
		await perform { try await pins.forgetAll() }
	}

	private func perform(_ change: () async throws -> Void) async {
		do {
			try await change()
		} catch {
			failure = String(localized: .Settings.knownCertificatesChangeFailed(error.localizedDescription))
		}
		await load()
	}
}
