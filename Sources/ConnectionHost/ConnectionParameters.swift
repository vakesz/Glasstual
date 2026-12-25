// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network
import os
import Security

/// Where a connection dials when a proxy stands in front of the server.
struct ProxyEndpoint: Sendable, Equatable {
	let host: String
	let port: UInt16

	static let torAddress = "127.0.0.1"
	/// Tor Browser's port, then the one a Tor service of its own listens on.
	static let torPorts: [UInt16] = [9150, 9050]
}

/** The Network.framework parameters a configuration asks for.

 The configuration determines which IP versions to dial, which protocol versions
 and cipher suites the handshake offers, and which proxy routes the connection.
 A configured client identity is resolved from the keychain during construction;
 an unavailable identity fails the connection before any traffic is sent. */
enum ConnectionParameters {
	static func tcp(for config: ConnectionConfig) -> TCP {
		switch config.addressType {
		case .v4:
			TCP { IP().version(.v4) }
		case .v6:
			TCP { IP().version(.v6) }
		case .default:
			TCP()
		}
	}

	/** The handshake as configured, without its certificate validator: who the
	 peer has to be is the socket's question, not the configuration's.

	 `offeringLegacyCipherSuites` is the transport's own second attempt, never a
	 setting: it adds the suites with no forward secrecy *after* the selected
	 ones, so a server that has anything better still picks it. Everything else
	 about the handshake -- the minimum protocol version, the client identity,
	 the certificate validation the socket adds -- is the same on both dials.

	 `TLS.cipherSuites(_:)` replaces the list rather than adding to it, so the
	 legacy suites go in the same call as the selected ones. The system default
	 is a group, which cannot be extended, so its retry names the group's suites
	 instead. The compatibility group is no substitute: it leads with RSA key
	 exchange and adds 3DES. */
	static func tls(for config: ConnectionConfig, offeringLegacyCipherSuites: Bool) throws -> TLS {
		var tls = TLS { tcp(for: config) }
			.version(min: SecureTransportSupport.minimumProtocolType)

		if let identity = try clientIdentity(for: config) {
			tls = tls.localIdentity(identity)
		}

		let selected = SecureTransportSupport.cipherSuites(inCollection: config.cipherSuites)

		if offeringLegacyCipherSuites {
			let forwardSecret = selected.isEmpty ? systemDefaultSuites : selected
			tls = tls.cipherSuites(suiteValues(forwardSecret + SecureTransportSupport.legacyCipherSuites))
		} else if selected.isEmpty {
			tls = tls.cipherSuiteGroups([.default])
		} else {
			tls = tls.cipherSuites(suiteValues(selected))
		}

		return tls
	}

	/** The TLS 1.2 suites of the platform's default group, in the order its
	 handshake offers them. The TLS 1.3 suites are offered whatever the list.
	 `LegacyCipherSuiteRetryOfferTests` checks this against what the default
	 group actually sends, so a platform that changes the group is noticed. */
	private static let systemDefaultSuites: [NSNumber] = [
		0xC02C, 0xC02B, 0xCCA9, 0xC030, 0xC02F, 0xCCA8, 0xC00A, 0xC009, 0xC014, 0xC013,
	].map { NSNumber(value: $0 as UInt16) }

	/// The suites the framework negotiates from. A raw value outside
	/// `tls_ciphersuite_t` is not a weaker choice but no choice at all, which is
	/// why `SecureTransportTests` pins every list against the enum.
	private static func suiteValues(_ suites: [NSNumber]) -> [tls_ciphersuite_t] {
		suites.compactMap { tls_ciphersuite_t(rawValue: $0.uint16Value) }
	}

	/// Routes the connection through `proxy`, or without one the way the
	/// configuration asks: around every proxy, or by the system's settings.
	static func applyProxy(
		_ config: ConnectionConfig,
		through proxy: ProxyEndpoint?,
		to parameters: NWParameters,
		uniqueIdentifier: String
	) {
		guard let proxy else {
			/* The default privacy context consults the system proxy settings
			 (including PAC), so automatic needs nothing configured. */
			parameters.preferNoProxies = config.proxyType != .automatic

			return
		}

		let endpoint = NWEndpoint.hostPort(
			host: NWEndpoint.Host(proxy.host),
			port: NWEndpoint.Port(integerLiteral: proxy.port)
		)

		var proxyConfiguration = if config.proxyType == .HTTP {
			ProxyConfiguration(httpCONNECTProxy: endpoint)
		} else {
			ProxyConfiguration(socksv5Proxy: endpoint)
		}

		/* A proxy the user asked for must be used; never fall back to a
		 direct connection. */
		proxyConfiguration.allowFailover = false

		/* A user name alone is a credential too: the proxy is offered an empty
		 password and decides. */
		if config.proxyType != .tor, let username = config.proxyUsername, username.isEmpty == false {
			proxyConfiguration.applyCredential(username: username, password: config.proxyPassword ?? "")
		}

		let privacyContext = NWParameters.PrivacyContext(description: "Glasstual.IRCConnection.\(uniqueIdentifier)")

		privacyContext.proxyConfigurations = [proxyConfiguration]

		parameters.setPrivacyContext(privacyContext)

		parameters.preferNoProxies = false
	}

	/** The client-side identity this connection presents, when one is configured.

	 Resolving the keychain reference for each handshake also catches an identity
	 that was removed or whose private key is no longer accessible. */
	private static func clientIdentity(for config: ConnectionConfig) throws -> sec_identity_t? {
		guard let certificateData = config.identityClientSideCertificate else {
			return nil
		}

		var certificateObject: CFTypeRef?

		var status = SecItemCopyMatching(
			[
				kSecClass: kSecClassCertificate,
				kSecValuePersistentRef: certificateData,
				kSecReturnRef: true,
			] as CFDictionary, &certificateObject
		)

		if status != errSecSuccess {
			ConnectionHostLog.connection.error("Client certificate lookup failed: \(status, privacy: .public)")

			throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
		}

		guard let certificateObject,
		      CFGetTypeID(certificateObject) == SecCertificateGetTypeID()
		else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
		}
		// Security exposes the typed certificate through a CFTypeRef result.
		let certificate = unsafeDowncast(certificateObject, to: SecCertificate.self)

		var identity: SecIdentity?

		status = SecIdentityCreateWithCertificate(nil, certificate, &identity)

		guard status == noErr, let identity else {
			ConnectionHostLog.connection.error("Client identity lookup failed: \(status, privacy: .public)")

			throw NSError(domain: NSOSStatusErrorDomain, code: Int(status == errSecSuccess ? errSecItemNotFound : status))
		}

		return try SecureTransportSupport.localIdentity(identity)
	}
}
