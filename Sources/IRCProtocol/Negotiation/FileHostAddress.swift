// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Where a server takes uploaded files, as `soju.im/FILEHOST` names it.

 The address receives files and the account's sign-in, so it is held to more
 than its specification asks: only `https`, whatever the IRC connection uses,
 and nothing in it that would make it read differently from where it leads. */
public nonisolated struct FileHostAddress: Sendable, Equatable {
	/// The longest address kept, in bytes.
	public static let maximumLength = 2048

	public let url: URL
	/// The host the address leads to, as a person should be shown it. A port
	/// other than the usual one is part of it.
	public let displayHost: String
	/// The host without its port, for comparing it with the chat server's.
	public let host: String

	init?(_ value: String) {
		guard value.utf8.count <= Self.maximumLength, let url = Self.webAddress(value),
		      url.fragment == nil, let host = url.host(percentEncoded: true)
		else { return nil }

		self.url = url
		self.host = host.lowercased()
		displayHost = if let port = url.port, port != 443 {
			(host.contains(":") ? "[\(host)]" : host).lowercased() + ":\(port)"
		} else {
			host.lowercased()
		}
	}

	/** `value` as an `https` address with a plain host and no user name.

	 Only printable ASCII passes: a server writes any other character encoded,
	 and a host name in another script arrives as the `xn--` name it stands for,
	 so it cannot pass for a familiar one. A relative `value` is resolved
	 against `base`. */
	public static func webAddress(_ value: String, relativeTo base: URL? = nil) -> URL? {
		guard value.isEmpty == false, value.utf8.allSatisfy({ (0x21 ... 0x7E).contains($0) }),
		      URL(string: value, encodingInvalidCharacters: false) != nil,
		      let url = URL(string: value, relativeTo: base)?.absoluteURL,
		      let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
		      components.scheme?.lowercased() == "https",
		      components.user == nil, components.password == nil,
		      let host = components.encodedHost, host.isEmpty == false, host.contains("%") == false
		else { return nil }

		return url
	}
}
