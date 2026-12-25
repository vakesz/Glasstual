import Foundation

/// As ``DCCSuccessScenario``, but the sender stops part-way and the reader
/// cancels the transfer: the partial bytes are kept under the staged name,
/// acknowledged and exact.
struct DCCCancelScenario: Scenario {
	let name = "dccCancel"
	let budget = Duration.seconds(150)

	func run(_ context: ScenarioContext) async throws {
		let (peer, dcc) = try await context.launchDCC(.dccCancel)
		try await context.acceptFirstOffer()
		let staged = dcc.filename + ".part"
		try await context.awaitDownload(of: staged, holding: DCCFixturePeer.partialSize)
		try await context.driver.button(AccessibilityIdentifier.fileTransfersStop, inWindow: AccessibilityIdentifier.fileTransfersWindow)
		try await context.requireDownload(of: staged, from: dcc, expecting: DCCFixturePeer.partialSize)
		try await context.finishDCC(peer)
	}
}
