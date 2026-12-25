// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Prompt localization")
struct PromptLocalizationTests {
	private static func request(_ link: String) throws -> ServerConnectionRequest {
		try #require(URLComponents(string: link).flatMap(IRCLink.init(components:))).connectionRequest()
	}

	@Test("A connection link prompt names the server and what the link opens there")
	func connectionLinkTitles() throws {
		let start = "You have clicked a link that will connect you to “irc.example.com”"
		func title(_ link: String) throws -> String {
			try PromptStrings.ConnectionLink.title(for: Self.request(link))
		}

		try expectLocalizedCopy(title("irc://irc.example.com"), .Prompts.linkServerTitle("irc.example.com"), start)
		try expectLocalizedCopy(
			title("irc://irc.example.com/swift"),
			.Prompts.youHaveClickedALink("irc.example.com", "#swift"),
			start + " and join the channel #swift"
		)
		try expectLocalizedCopy(
			title("irc://irc.example.com/swift,macos"),
			.Prompts.youHaveClickedALinkThatWillConnect("irc.example.com", "#swift, #macos"),
			start + " and join the channels: #swift, #macos"
		)
		try expectLocalizedCopy(
			title("irc://irc.example.com/alice,isuser"),
			.Prompts.linkConversationTitle("irc.example.com", "alice"),
			start + " and open a conversation with alice"
		)
	}

	@Test("The question about a new server says where it is and whether the connection is encrypted")
	func newServerBodies() throws {
		let secure = try PromptStrings.ConnectionLink.newServerBody(for: Self.request("ircs://irc.example.com"))
		let plain = try PromptStrings.ConnectionLink.newServerBody(for: Self.request("irc://irc.example.com"))

		/* A port is a number to dial, so it is never grouped. */
		#expect(secure == String(localized: .Prompts.linkNewServerSecureBody("irc.example.com", "6697")))
		#expect(plain == String(localized: .Prompts.linkNewServerUnencryptedBody("irc.example.com", "6667")))
	}

	@Test("The transport security summary marks a deprecated cipher suite")
	func transportSecurityUsesTypedCipherStatus() throws {
		try expectLocalizedCopy(PromptStrings.TransportSecurity.cipherSummary(
			policyName: "TLS 1.3", cipherSuite: "TLS_AES_256_GCM_SHA384", status: .current
		), .Prompts.withTheCipherSuite("TLS 1.3", "TLS_AES_256_GCM_SHA384"),
		"TLS 1.3 with the cipher suite: TLS_AES_256_GCM_SHA384")
		try expectLocalizedCopy(PromptStrings.TransportSecurity.cipherSummary(
			policyName: "TLS 1.2", cipherSuite: "TLS_RSA_WITH_AES_128_CBC_SHA", status: .deprecated
		), .Prompts.withTheCipherSuiteDeprecated("TLS 1.2", "TLS_RSA_WITH_AES_128_CBC_SHA"),
		"TLS 1.2 with the cipher suite: TLS_RSA_WITH_AES_128_CBC_SHA (deprecated)")
		let cipher = "TLS 1.3 with the cipher suite: TLS_AES_256_GCM_SHA384"
		try expectLocalizedCopy(PromptStrings.TransportSecurity.certificateSummary(
			policyName: "irc.example.com", cipherSummary: cipher
		), .Prompts.encryptionWithADigitalCertificateKeepsInformation("irc.example.com", cipher), """
		Encryption with a digital certificate keeps information private as it’s sent to or from the server “irc.example.com”

		Information encrypted using: TLS 1.3 with the cipher suite: TLS_AES_256_GCM_SHA384
		""")
	}
}
