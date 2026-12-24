import Foundation

/// A passive `DCC SSEND` from a peer never seen before: accepting it asks
/// about the peer's certificate, Trust and Remember lets the handshake finish,
/// and the file arrives byte for byte over TLS.
struct DCCSecureScenario: Scenario {
	let name = "dccSecure"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		let (peer, dcc) = try await context.launchDCC(.dccSecure)
		try await context.receiveTrustedSecureTransfer(from: dcc)
		try await context.finishDCC(peer)
	}
}
