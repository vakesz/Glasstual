// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What reaches the message field: files on their way out, and links on their way back.
@MainActor
@Suite("File uploads in the message field", .serialized)
struct FileUploadMessageFieldTests {
	private nonisolated static let longText = (1 ... 11).map { "line \($0)" }.joined(separator: "\n")

	private func advertise(on fixture: InputDraftsFixture) throws {
		fixture.session.setConnectionTransportForTesting(.connected)
		fixture.session.supportInfo.processConfigurationData("soju.im/FILEHOST=https://irc.example.org/uploads")
		try #require(FileUploads.isAvailable(in: fixture.channel))
	}

	// MARK: - The link

	@Test("The link goes to the conversation it was uploaded for, not the one open now")
	func linkGoesToItsConversation() throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		let link = try #require(URL(string: "https://irc.example.org/uploads/abc"))
		withHistoryPerSelection(true) {
			fixture.window.select(fixture.channel)
			fixture.field.stringValue = "look:"
			fixture.window.select(fixture.other)
			fixture.field.stringValue = "something else"

			fixture.window.addUploadedLink(link, to: fixture.channel.uniqueIdentifier, replacing: nil)

			#expect(fixture.field.stringValue == "something else")
			fixture.window.select(fixture.channel)
			#expect(fixture.field.stringValue.hasPrefix("look:"))
			#expect(fixture.field.stringValue.contains(link.absoluteString))
		}
	}

	@Test("The link takes the place of the text that was uploaded, and leaves the rest")
	func linkReplacesText() throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		let link = try #require(URL(string: "https://irc.example.org/uploads/abc"))
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "log: " + Self.longText

		fixture.window.addUploadedLink(link, to: fixture.channel.uniqueIdentifier, replacing: Self.longText)

		#expect(fixture.field.stringValue.contains("line 1") == false)
		#expect(fixture.field.stringValue.hasPrefix("log: "))
		#expect(fixture.field.stringValue.contains(link.absoluteString))
	}

	@Test("Text that was changed meanwhile stays")
	func editedTextStays() throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		let link = try #require(URL(string: "https://irc.example.org/uploads/abc"))
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "mine"

		fixture.window.addUploadedLink(link, to: fixture.channel.uniqueIdentifier, replacing: Self.longText)

		#expect(fixture.field.stringValue.hasPrefix("mine"))
		#expect(fixture.field.stringValue.contains(link.absoluteString))
	}

	// MARK: - The offer

	@Test("Text is long past ten lines or four thousand bytes", arguments: [
		("short", false),
		((1 ... 10).map(String.init).joined(separator: "\n"), false),
		((1 ... 11).map(String.init).joined(separator: "\n"), true),
		(String(repeating: "a", count: 4000), false),
		(String(repeating: "a", count: 4001), true),
	])
	func length(text: String, isLong: Bool) {
		#expect(LongPasteOffer.isLong(text) == isLong)
	}

	@Test("A long paste is offered in its conversation until it is gone")
	func offer() throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		try advertise(on: fixture)
		let offer = LongPasteOffer()
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = "log: " + Self.longText

		offer.consider(Self.longText, pastedInto: fixture.field, in: fixture.channel)
		#expect(offer.text == Self.longText)
		#expect(offer.isOffered(in: fixture.channel.uniqueIdentifier))
		#expect(offer.isOffered(in: fixture.other.uniqueIdentifier) == false)

		offer.fieldDidChange("more log: " + Self.longText, in: fixture.channel)
		#expect(offer.text != nil)
		offer.fieldDidChange("sent", in: fixture.channel)
		#expect(offer.text == nil)
	}

	@Test("Nothing is offered without a file host, or when it is turned off")
	func noOffer() throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		let offer = LongPasteOffer()
		fixture.field.stringValue = Self.longText
		offer.consider(Self.longText, pastedInto: fixture.field, in: fixture.channel)
		#expect(offer.text == nil)

		try advertise(on: fixture)
		let setting = SettingsKeys.Input.offersLongPasteUpload
		let previous = setting.storedValue
		defer { setting.storedValue = previous }
		setting.value = false
		offer.consider(Self.longText, pastedInto: fixture.field, in: fixture.channel)
		#expect(offer.text == nil)
	}

	@Test("A paste that carries a secret, or lands beside one, is not offered", arguments: [
		("/msg NickServ identify hunter2\n" + longText, ""),
		(longText, "/msg NickServ identify "),
	])
	func secretIsNotOffered(paste: String, before: String) throws {
		let fixture = try InputDraftsFixture()
		defer { fixture.close() }
		try advertise(on: fixture)
		let offer = LongPasteOffer()
		fixture.window.select(fixture.channel)
		fixture.field.stringValue = before + paste

		offer.consider(paste, pastedInto: fixture.field, in: fixture.channel)

		#expect(offer.text == nil)
	}

	// MARK: - The pasteboard

	private func withPasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		try body(pasteboard)
	}

	@Test("Copied files are files, though their names come along as text")
	func files() {
		withPasteboard { pasteboard in
			let url = URL(fileURLWithPath: "/tmp/a.txt")
			pasteboard.declareTypes([.fileURL, .string], owner: nil)
			pasteboard.setString(url.absoluteString, forType: .fileURL)
			pasteboard.setString("a.txt", forType: .string)

			#expect(FileUploadPasteboard.kinds(on: pasteboard) == [.files, .text])
			#expect(FileUploadPasteboard.sources(on: pasteboard) == [.file(url)])
		}
	}

	@Test("An image is uploaded alone, and gives way to text beside it")
	func image() {
		let data = Data("png".utf8)
		withPasteboard { pasteboard in
			pasteboard.declareTypes([.png], owner: nil)
			pasteboard.setData(data, forType: .png)
			#expect(FileUploadPasteboard.kinds(on: pasteboard) == .image)
			#expect(FileUploadPasteboard.sources(on: pasteboard) == [.image(data)])

			pasteboard.declareTypes([.png, .string], owner: nil)
			pasteboard.setData(data, forType: .png)
			pasteboard.setString("cells", forType: .string)
			#expect(FileUploadPasteboard.sources(on: pasteboard).isEmpty)
		}
	}

	@Test("A copied web address is text, not a file")
	func webAddress() {
		withPasteboard { pasteboard in
			pasteboard.clearContents()
			pasteboard.writeObjects([NSURL(string: "https://example.org")!])
			#expect(FileUploadPasteboard.kinds(on: pasteboard).contains(.files) == false)
			#expect(FileUploadPasteboard.sources(on: pasteboard).isEmpty)
		}
	}
}
