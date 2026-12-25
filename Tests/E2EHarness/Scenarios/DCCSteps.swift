import Foundation

/// Steps the DCC and XDCC scenarios share.
extension ScenarioContext {
	/// Launches against the peer for `mode`, which offers over passive DCC, and
	/// registers. Returns the IRC peer and its DCC side.
	func launchDCC(_ mode: FixtureMode) async throws -> (peer: LoopbackPeer, dcc: DCCFixturePeer) {
		let peer = try await launchRegistered(mode, passiveDCC: true)
		guard let dcc = peer.dcc else { throw HarnessFailure.setup("The DCC peer did not start") }
		return (peer, dcc)
	}

	/// Asks the fixture for its first file, opens File Transfers and starts it.
	func acceptFirstOffer() async throws {
		try await send("/msg fixture E2E_DCC_OFFER")
		// An unsolicited offer does not steal focus: open the list the way a reader does.
		try await driver.menu("fileTransfers")
		try await startOfferedTransfer(knowing: [])
	}

	/// Accepts the fixture's first file, trusts the certificate its sender
	/// presents and checks the download.
	func receiveTrustedSecureTransfer(from dcc: DCCFixturePeer) async throws {
		try await acceptFirstOffer()
		try await answerAlert(
			AccessibilityIdentifier.dccCertificateFirstUse,
			with: AccessibilityIdentifier.alertDefaultButton(AccessibilityIdentifier.dccCertificateFirstUse)
		)
		try await requireDownload(of: dcc.filenames[0], from: dcc)
	}

	/// Selects the transfer that is listed beyond `known` and starts it.
	func startOfferedTransfer(knowing known: Set<String>) async throws {
		let listed = try await until("the offered transfer is listed") { () throws -> Set<String>? in
			guard let window = try driver.window(AccessibilityIdentifier.fileTransfersWindow) else { return nil }
			let identities = try driver.all(withPrefix: AccessibilityIdentifier.fileTransferFilenamePrefix, in: window)
				.map { String($0.0.dropFirst(AccessibilityIdentifier.fileTransferFilenamePrefix.count)) }
			guard identities.count > known.count else { return nil }
			guard identities.count == known.count + 1, identities.allSatisfy({ UUID(uuidString: $0) != nil }),
			      known.isSubset(of: identities)
			else { throw HarnessFailure.assertion("Expected one more transfer row named by a transfer UUID") }
			return Set(identities)
		}
		guard let transfer = listed.subtracting(known).first else {
			throw HarnessFailure.assertion("The offered transfer is not listed")
		}
		try await driver
			.select(AccessibilityIdentifier.fileTransferRow(transfer)) {
				try self.driver.window(AccessibilityIdentifier.fileTransfersWindow)
			}
		try await driver.button(AccessibilityIdentifier.fileTransfersStart, inWindow: AccessibilityIdentifier.fileTransfersWindow)
	}

	/// Waits until `size` bytes of `filename` are in the run's Downloads folder.
	func awaitDownload(of filename: String, holding size: Int) async throws {
		let file = sandbox.downloads.appendingPathComponent(filename)
		try await until("the download holds \(size) bytes") {
			(try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int == size
		}
	}

	/// Waits for the first `size` bytes of the file and for the sender to see
	/// the transfer end, and requires exactly those bytes, all acknowledged.
	func requireDownload(
		of filename: String,
		from dcc: DCCFixturePeer,
		expecting size: Int = DCCFixturePeer.size
	) async throws {
		try await awaitDownload(of: filename, holding: size)
		try await until("the sender saw the transfer end") { dcc.outcome != nil }
		let bytes = try Data(contentsOf: sandbox.downloads.appendingPathComponent(filename))
		guard bytes == DCCFixturePeer.bytes.prefix(size), dcc.acknowledged == size else {
			throw HarnessFailure.assertion("The downloaded bytes or the acknowledgements did not match the fixture")
		}
		note("DCC: \(bytes.count) bytes, SHA-256 \(DCCFixturePeer.hash(bytes)), \(dcc.outcome ?? "")")
	}

	/// Closes the File Transfers window if it is up, tells the fixture the
	/// transfers are over and quits, all on the one IRC connection.
	func finishDCC(_ peer: LoopbackPeer) async throws {
		try await close(window: AccessibilityIdentifier.fileTransfersWindow)
		try await selectRow("server", ScenarioContext.network)
		try await send("/msg fixture E2E_DCC_DONE")
		try await until("the sender finished on the same IRC connection") { peer.evidence.interactionStage == 2 }
		try await quit(peerSeesQuit: true)
		guard peer.evidence.connections == 1 else {
			throw HarnessFailure.assertion("The transfers took more than one IRC connection")
		}
	}
}
