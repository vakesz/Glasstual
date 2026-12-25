// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("Mask normalizer")
struct MaskNormalizerTests {
	private nonisolated static let unadvertised = ExtendedBanSyntax()
	private nonisolated static let dollar = ExtendedBanSyntax(prefix: "$", types: ["a", "j", "r"], accountNames: ["a"])
	private nonisolated static let tilde = ExtendedBanSyntax(prefix: "~", types: ["a", "c"], accountNames: ["account"])
	private nonisolated static let bare = ExtendedBanSyntax(prefix: "", types: ["U"], accountNames: ["account"])

	@Test(
		"A nickname, host or address becomes the mask the list holds, whatever the server's extended bans look like",
		arguments: [unadvertised, dollar, tilde, bare],
		[
			("troll", "troll!*@*"),
			("  troll  ", "troll!*@*"),
			("troll!ident", "troll!ident@*"),
			("ident@host.example", "*!ident@host.example"),
			("~ident@host.example", "*!~ident@host.example"),
			("host.example", "*!*@host.example"),
			("192.0.2.7", "*!*@192.0.2.7"),
			("2001:db8::1", "*!*@2001:db8::1"),
			("2001:db8::/32", "*!*@2001:db8::/32"),
			("::1", "*!*@::1"),
			("~ident@2001:db8::1", "*!~ident@2001:db8::1"),
			("libera/staff/bob", "*!*@libera/staff/bob"),
			("troll!ident@host.example", "troll!ident@host.example"),
		]
	)
	func expands(syntax: ExtendedBanSyntax, mask: (input: String, expected: String)) {
		#expect(MaskNormalizer.normalize(mask.input, extendedBans: syntax) == .success(mask.expected))
	}

	@Test("An extended ban is sent as it was typed", arguments: [
		(unadvertised, "$a:account"), (unadvertised, "$a"), (unadvertised, "~a:account"),
		(dollar, "$a:account"), (dollar, "$a"), (dollar, "$~a"), (dollar, "$x:unlisted"),
		(tilde, "~a:account"), (tilde, "~account:account"),
		(bare, "account:foo"), (bare, "U:foo"),
	])
	func keepsExtendedBans(syntax: ExtendedBanSyntax, mask: String) {
		#expect(MaskNormalizer.normalize(mask, extendedBans: syntax) == .success(mask))
	}

	@Test("Text that only resembles an extended ban is a hostmask", arguments: [
		(unadvertised, "~troll", "~troll!*@*"),
		(bare, "unlisted:foo", "*!*@unlisted:foo"),
		(bare, "account::foo", "*!*@account::foo"),
	])
	func resemblanceIsNotEnough(syntax: ExtendedBanSyntax, input: String, expected: String) {
		#expect(MaskNormalizer.normalize(input, extendedBans: syntax) == .success(expected))
	}

	@Test("Text that cannot be one parameter is rejected")
	func rejects() {
		func normalize(_ text: String) -> Result<String, MaskNormalizer.Rejection> {
			MaskNormalizer.normalize(text, extendedBans: Self.unadvertised)
		}
		#expect(normalize("   ") == .failure(.empty))
		#expect(normalize("a b") == .failure(.containsWhitespace))
		#expect(normalize(":nick") == .failure(.startsWithColon))
		#expect(normalize(String(repeating: "a", count: 201)) == .failure(.tooLong))
	}
}
