import Foundation

/// As ``DCCSuccessScenario``, but the sender stops part-way and the reader
/// cancels the transfer: the partial bytes are kept, acknowledged and exact.
struct DCCCancelScenario: Scenario {
	let name = "dccCancel"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		let (peer, dcc) = try await context.launchDCC(.dccCancel)
		try await context.acceptFirstOffer()
		try await context.awaitDownload(of: dcc.filename, holding: DCCFixturePeer.partialSize)
		try await context.driver.button(AXID.fileTransfersStop, inWindow: AXID.fileTransfersWindow)
		try await context.requireDownload(of: dcc.filename, from: dcc, expecting: DCCFixturePeer.partialSize)
		try await context.finishDCC(peer)
	}
}
