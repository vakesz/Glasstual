// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension CTCPPolicy {
	/// The characters a form field keeps as they are. `&`, `=` and `+` are the
	/// form's own syntax, and `&` also opens a local channel name.
	private static let formFieldAllowedCharacters = CharacterSet.urlQueryAllowed.subtracting(
		CharacterSet(charactersIn: "&=+")
	)

	/// `fields` written as `key=value&…`, each side percent-encoded so that no
	/// value can be read back as the form's syntax.
	public static func formEncoded(_ fields: [(key: String, value: String)]) -> String {
		fields.map { field in
			encodedFormField(field.key) + "=" + encodedFormField(field.value)
		}.joined(separator: "&")
	}

	private static func encodedFormField(_ string: String) -> String {
		string.addingPercentEncoding(withAllowedCharacters: formFieldAllowedCharacters) ?? ""
	}

	/// The fields of a `key=value&…` form, percent-decoded. A field whose
	/// encoding is invalid is dropped.
	public static func formData(_ text: String) -> [String: String] {
		// The text is server-controlled and may repeat a key, so duplicates
		// must merge rather than trap. The first occurrence wins.
		Dictionary(
			text.split(separator: "&").compactMap { field -> (String, String)? in
				let pair = field.split(separator: "=", maxSplits: 1)
				guard pair.count == 2,
				      let key = String(pair[0]).removingPercentEncoding,
				      let value = String(pair[1]).removingPercentEncoding
				else { return nil }
				return (key, value)
			},
			uniquingKeysWith: { first, _ in first }
		)
	}
}
