import AppKit
import ApplicationServices

/** A pasted image is not uploaded before its reader agrees: a sheet names the
 host it would go to, and Cancel leaves neither an upload nor a link.

 The image goes in through the general pasteboard, as a paste does. What was on
 the pasteboard is put back. */
struct UploadDeclineScenario: Scenario {
	let name = "uploadDecline"
	let budget = Duration.seconds(120)

	func run(_ context: ScenarioContext) async throws {
		try await context.launchRegistered(.uploadDecline)
		try await context.send("/join #e2e")
		try await context.selectRow("channel", "#e2e")
		try await context.until("the channel is joined") {
			try context.rowState("channel", "#e2e") == SidebarRowState.joined.rawValue
		}

		let pasteboard = PasteboardLoan()
		defer { pasteboard.giveBack() }
		try pasteboard.put(Self.image())
		try await context.driver.menu("paste")

		try await context.until("the sheet names the file host") {
			guard let sheet = try context.uploadSheet(),
			      let host = try context.driver.find(AccessibilityIdentifier.fileUploadHost, in: sheet) else { return false }
			return try context.driver.value(host) == FileHostFixture.host
		}
		try await context.driver.press("decline the upload") {
			try context.uploadSheet().flatMap { try context.driver.find(AccessibilityIdentifier.fileUploadCancel, in: $0) }
		}
		try await context.until("the sheet closes and leaves no upload") {
			guard let window = try context.mainWindow() else { return false }
			return try context.uploadSheet() == nil
				&& context.driver.find(AccessibilityIdentifier.fileUploadRow, in: window) == nil
		}
		try await context.messageInput(holds: "")
		try await context.quit(peerSeesQuit: true)
	}

	private static func image() throws -> Data {
		guard let bitmap = NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
			hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		), let data = bitmap.representation(using: .png, properties: [:])
		else { throw HarnessFailure.setup("Could not make an image to paste") }
		return data
	}
}

private extension ScenarioContext {
	func uploadSheet() throws -> AXUIElement? {
		try mainWindow().flatMap { try driver.find(AccessibilityIdentifier.fileUploadSheet, in: $0) }
	}
}

/// The general pasteboard, borrowed for one paste.
private struct PasteboardLoan {
	private let previous: [[NSPasteboard.PasteboardType: Data]]

	init() {
		previous = (NSPasteboard.general.pasteboardItems ?? []).map { item in
			Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
		}
	}

	func put(_ png: Data) throws {
		NSPasteboard.general.clearContents()
		guard NSPasteboard.general.setData(png, forType: .png) else {
			throw HarnessFailure.setup("Could not write to the pasteboard")
		}
	}

	func giveBack() {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.writeObjects(previous.map { contents in
			let item = NSPasteboardItem()
			for (type, data) in contents {
				item.setData(data, forType: type)
			}
			return item
		})
	}
}
