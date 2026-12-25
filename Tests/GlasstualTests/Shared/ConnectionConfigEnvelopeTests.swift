// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Testing

/// The connection host receives its configuration as a value inside an
/// `NSSecureCoding` envelope, so everything it needs has to survive the
/// archive-and-unarchive that `NSXPCConnection` performs, and what it cannot act
/// on has to be refused whole.
@Suite("Connection configuration XPC envelope")
nonisolated struct ConnectionConfigEnvelopeTests {
	private func sampleConfig() -> ConnectionConfig {
		var config = ConnectionConfig()
		config.diagnostics = ConnectionDiagnostics()
		config.serverAddress = "irc.example.test"
		config.serverPort = 6697
		config.addressType = .v6
		config.connectionPrefersSecuredConnection = true
		config.cipherSuites = .intermediate
		config.connectionShouldValidateCertificateChain = false
		config.connectionRequiresTrustedCertificate = true
		config.acceptedCertificateFingerprint = Data(repeating: 7, count: 32)
		config.allowsLegacyCipherSuites = true
		config.identityClientSideCertificate = Data([0x01, 0x02, 0x03])
		config.proxyType = .socks5
		config.proxyAddress = "proxy.example.test"
		config.proxyPort = 1081
		config.proxyUsername = "user"
		config.proxyPassword = "hunter2"
		config.keepsAppAwake = true
		config.setFloodControl(delayInterval: 5, maximumMessages: 3)

		return config
	}

	/// What the host decodes, or nil when it refuses the envelope.
	private func roundTrip(_ config: ConnectionConfig) -> ConnectionConfig? {
		ConnectionConfigEnvelope.roundTrip(ConnectionConfigEnvelope(config: config))
	}

	/// What the host decodes when the configuration's property list was changed
	/// on the way.
	private func decoded(changing change: (inout [String: Any]) -> Void) throws -> ConnectionConfig? {
		let data = try PropertyListEncoder().encode(sampleConfig())
		let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
		var encoded = try #require(plist as? [String: Any])
		change(&encoded)
		let crafted = try PropertyListSerialization.data(fromPropertyList: encoded, format: .binary, options: 0)

		let archiver = NSKeyedArchiver(requiringSecureCoding: true)
		archiver.encode(crafted as NSData, forKey: "config")
		archiver.finishEncoding()
		let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
		unarchiver.requiresSecureCoding = true

		return ConnectionConfigEnvelope(coder: unarchiver)?.config
	}

	@Test("Every setting survives the envelope")
	func envelopeRoundTrips() {
		let config = sampleConfig()

		#expect(roundTrip(config) == config)
	}

	@Test("An unchanged property list is accepted, so each refusal below is about its change")
	func unchangedPropertyListIsAccepted() throws {
		#expect(try decoded { _ in } != nil)
	}

	@Test("A new configuration checks certificates and has nothing approved")
	func defaultsAreSecure() {
		let config = ConnectionConfig()

		#expect(config.connectionShouldValidateCertificateChain)
		#expect(config.acceptedCertificateFingerprint == nil)
		#expect(config.allowsLegacyCipherSuites == false)
		#expect(roundTrip(config) == config)
	}

	@Test(
		"A configuration that lost a setting is refused rather than completed",
		arguments: [
			"connectionShouldValidateCertificateChain", "connectionRequiresTrustedCertificate",
			"connectionPrefersSecuredConnection", "allowsLegacyCipherSuites", "proxyType", "serverPort", "transport",
		]
	)
	func missingSettingIsRefused(key: String) throws {
		var wasPresent = false
		let config = try decoded { wasPresent = $0.removeValue(forKey: key) != nil }

		#expect(wasPresent)
		#expect(config == nil)
	}

	@Test("A value this build does not know is refused", arguments: ["proxyType", "addressType", "cipherSuites"])
	func unknownValueIsRefused(key: String) throws {
		#expect(try decoded { $0[key] = 200 } == nil)
	}

	@Test("An out-of-range flood-control value leaves the setting as it was")
	func floodControlValuesAreClamped() {
		var config = ConnectionConfig()
		config.setFloodControl(delayInterval: 5, maximumMessages: 4)
		config.setFloodControl(delayInterval: 900, maximumMessages: 0)

		#expect(config.floodControlDelayInterval == 5)
		#expect(config.floodControlMaximumMessages == 4)
	}

	/// Decoding writes the two settings directly, and the host narrows the
	/// message count to an `Int`: a property list can carry one no `Int` holds.
	@Test(
		"A decoded flood-control value outside the supported range is refused",
		arguments: ["floodControlDelayInterval", "floodControlMaximumMessages"], [0, 61, UInt64(Int.max) + 1, .max]
	)
	func floodControlOutsideTheRangeIsRefused(key: String, stored: UInt64) throws {
		#expect(try decoded { $0[key] = NSNumber(value: stored) } == nil)
	}

	@Test("A port of zero is refused", arguments: ["serverPort", "proxyPort"])
	func zeroPortIsRefused(key: String) throws {
		#expect(try decoded { $0[key] = 0 } == nil)
	}

	// MARK: - Transport

	private func roundTrip(path: String, subprotocols: [WebSocketSubprotocol] = [.text]) -> ConnectionConfig? {
		var config = sampleConfig()
		config.transport = .webSocket(WebSocketTransportOptions(path: path, subprotocols: subprotocols))

		return roundTrip(config)
	}

	@Test("A WebSocket transport survives the envelope")
	func webSocketTransportRoundTrips() {
		var config = sampleConfig()
		config.transport = .webSocket(WebSocketTransportOptions(path: "/irc?token=a%20b", subprotocols: [.binary, .text]))

		#expect(roundTrip(config) == config)
	}

	@Test("A transport this build cannot read is refused", arguments: ["a bare string", "an unknown kind", "no options"])
	func unreadableTransportIsRefused(_ shape: String) throws {
		let stored: Any = switch shape {
		case "a bare string": "webSocket"
		case "an unknown kind": ["carrierPigeon": [String: Any]()]
		default: ["webSocket": [String: Any]()]
		}

		#expect(try decoded { $0["transport"] = stored } == nil)
	}

	@Test(
		"A WebSocket path outside the rules is refused",
		arguments: [
			"",
			"irc",
			"/irc\r\nHost: evil",
			"/irc\n",
			"/irc\0",
			"/irc path",
			"/irc#fragment",
			"/irc%2",
			"/irc%zz",
			"/caf\u{E9}",
			"/" + String(repeating: "a", count: WebSocketTransportOptions.maximumPathLength),
		]
	)
	func invalidPathsAreRefused(path: String) {
		#expect(roundTrip(path: path) == nil)
	}

	@Test(
		"A valid WebSocket path is kept as written",
		arguments: ["/", "/irc", "/irc?x=1", "/webirc/kiwiirc/?a=b&c=%20", "/" + String(repeating: "a", count: 1023)]
	)
	func validPathsAreKept(path: String) throws {
		let config = try #require(roundTrip(path: path))

		#expect(config.transport == .webSocket(WebSocketTransportOptions(path: path, subprotocols: [.text])))
	}

	@Test(
		"A subprotocol offer that is empty or repeats itself is refused",
		arguments: [[], [.binary, .binary, .text]] as [[WebSocketSubprotocol]]
	)
	func invalidOfferIsRefused(offer: [WebSocketSubprotocol]) {
		#expect(roundTrip(path: "/", subprotocols: offer) == nil)
	}
}
