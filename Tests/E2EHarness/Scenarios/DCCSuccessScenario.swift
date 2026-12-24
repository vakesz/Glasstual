import Foundation

/// A passive DCC SEND offered over IRC: accepted from the File Transfers
/// window, written byte for byte into the run's own Downloads folder, and
/// acknowledged in full to the sender.
struct DCCSuccessScenario: Scenario {
	let name = "dccSuccess"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		let (peer, dcc) = try await context.launchDCC(.dccSuccess)
		try await context.acceptFirstOffer()
		try await context.requireDownload(of: dcc.filename, from: dcc)
		try await context.finishDCC(peer)
	}
}
