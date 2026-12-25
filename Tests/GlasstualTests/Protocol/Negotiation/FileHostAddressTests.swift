// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

/// The address a server names receives files and the account's sign-in.
@MainActor
@Suite("File host address")
struct FileHostAddressTests {
	@Test("An https address is shown by its host, and by its port when that is unusual", arguments: [
		("https://irc.example.org/uploads", "irc.example.org", "irc.example.org"),
		("https://Files.Example.ORG:443/up", "files.example.org", "files.example.org"),
		("https://files.example.org:8443/up?net=1", "files.example.org", "files.example.org:8443"),
		("https://xn--e1afmkfd.example/up", "xn--e1afmkfd.example", "xn--e1afmkfd.example"),
	])
	func usable(value: String, host: String, displayHost: String) throws {
		let address = try #require(FileHostAddress(value))
		#expect(address.host == host)
		#expect(address.displayHost == displayHost)
	}

	@Test("Anything that is not a plain https address is refused", arguments: [
		"",
		"http://irc.example.org/uploads",
		"ftp://irc.example.org/uploads",
		"irc.example.org",
		"/uploads",
		"//irc.example.org/uploads",
		"https:///uploads",
		"https://me@irc.example.org/uploads",
		"https://me:secret@irc.example.org/uploads",
		"https://irc.example.org@evil.example/uploads",
		"https://irc.example.org/uploads#part",
		"https://irc.example.org/up loads",
		"https://irc.example.org/\u{202E}sdaolpu",
		"https://пример.example/uploads",
		"https://irc%2Eexample.org/uploads",
		"https://irc.example.org/" + String(repeating: "a", count: FileHostAddress.maximumLength),
	])
	func refused(value: String) {
		#expect(FileHostAddress(value) == nil)
	}

	@Test("The server names, changes and withdraws its file host")
	func supportToken() {
		let info = ISupport()
		info.processConfigurationData("soju.im/FILEHOST=https://irc.example.org/uploads")
		#expect(info.fileHost?.host == "irc.example.org")

		info.processConfigurationData("soju.im/FILEHOST=https://files.example.org/uploads")
		#expect(info.fileHost?.host == "files.example.org")

		info.processConfigurationData("-soju.im/FILEHOST")
		#expect(info.fileHost == nil)
	}

	/// The server no longer means the first address, so it is not kept.
	@Test("A later address that cannot be used withdraws the one before it", arguments: [
		"soju.im/FILEHOST=http://irc.example.org/uploads", "soju.im/FILEHOST=", "soju.im/FILEHOST",
	])
	func unusableReplacement(token: String) {
		let info = ISupport()
		info.processConfigurationData("soju.im/FILEHOST=https://irc.example.org/uploads")

		info.processConfigurationData(token)

		#expect(info.fileHost == nil)
	}
}
