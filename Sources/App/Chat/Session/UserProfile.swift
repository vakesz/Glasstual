// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** A name someone set on the server, made safe to draw beside their nickname.

 The value comes from another user, so it is held to one short, visible line
 at construction: IRC formatting, control and bidirectional characters,
 invisible and tag characters, stacked combining marks and runs of spaces go,
 and the result is cut to a length that cannot crowd out the nickname. A value
 with nothing visible left is no name at all. */
nonisolated struct ProfileDisplayName: Sendable, Hashable {
	/// The raw value above this is dropped rather than cut.
	static let maximumWireBytes = 1024
	/// Characters kept before the name is cut with an ellipsis.
	static let maximumLength = 32

	let text: String

	init?(wireValue: String) {
		guard wireValue.utf8.count <= Self.maximumWireBytes,
		      let line = VisibleLine.make(from: wireValue, maximumLength: Self.maximumLength, keepsJoiners: false)
		else { return nil }

		text = line
	}
}

/// Something short a person says about themselves: their pronouns, a status
/// message, the software a bot runs. One visible line, cut when it is long.
nonisolated struct ProfileText: Sendable, Hashable {
	/// Characters kept before the text is cut with an ellipsis.
	static let maximumLength = 200

	let text: String

	init?(wireValue: String) {
		guard let line = VisibleLine.make(from: wireValue, maximumLength: Self.maximumLength, keepsJoiners: true) else {
			return nil
		}

		text = line
	}
}

/** A person's own page. Another person chose the address, so only an `https`
 one with a host counts, and one that carries a user name, which could pass
 for the host, does not. */
nonisolated struct ProfileHomepage: Sendable, Hashable {
	static let maximumWireBytes = 2048

	let url: URL
	/// The host as the address spells it, with an international name in its
	/// ASCII form, so that look-alike letters show.
	let host: String

	init?(wireValue: String) {
		guard wireValue.utf8.count <= Self.maximumWireBytes,
		      wireValue.unicodeScalars.contains(where: Self.isForbidden) == false,
		      let url = URL(string: wireValue), url.scheme?.lowercased() == "https",
		      url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil,
		      let host = url.host(percentEncoded: true), host.isEmpty == false
		else { return nil }

		self.url = url
		self.host = host
	}

	private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
		scalar.properties.isWhitespace || scalar.properties.generalCategory == .control
			|| scalar.properties.generalCategory == .format
	}
}

/// A profile picture someone set: an address with an optional `{size}` the
/// client fills in with the pixel size it wants.
nonisolated struct ProfileAvatar: Sendable, Hashable {
	static let maximumWireBytes = 2048
	static let sizePlaceholder = "{size}"

	let template: String

	init?(wireValue: String) {
		guard wireValue.utf8.count <= Self.maximumWireBytes else { return nil }

		template = wireValue

		guard url(pixelSize: 64) != nil else { return nil }
	}

	/// The address for an image `pixelSize` pixels across, or `nil` unless it
	/// is an HTTPS address with a host: pictures are fetched no other way.
	func url(pixelSize: Int) -> URL? {
		let address = template.replacingOccurrences(of: Self.sizePlaceholder, with: String(pixelSize))

		guard let url = URL(string: address), url.scheme?.lowercased() == "https",
		      url.host(percentEncoded: false)?.isEmpty == false
		else { return nil }

		return url
	}
}

/// A colour someone chose for their name: HTML-style six hexadecimal digits.
nonisolated struct ProfileColor: Sendable, Hashable {
	let red: UInt8
	let green: UInt8
	let blue: UInt8

	init(red: UInt8, green: UInt8, blue: UInt8) {
		self.red = red
		self.green = green
		self.blue = blue
	}

	/// Reads `#RRGGBB` or `RRGGBB`.
	init?(wireValue: String) {
		let digits = wireValue.hasPrefix("#") ? wireValue.dropFirst() : Substring(wireValue)

		guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
			return nil
		}

		red = UInt8((value >> 16) & 0xFF)
		green = UInt8((value >> 8) & 0xFF)
		blue = UInt8(value & 0xFF)
	}

	/// `#RRGGBB`, as `METADATA SET` sends it.
	var hexString: String {
		String(format: "#%02X%02X%02X", red, green, blue)
	}
}

/// What someone set about themselves, or a channel about itself, through
/// `draft/metadata-2`. Presentation only: none of it names anyone.
nonisolated struct UserProfile: Sendable, Hashable {
	var displayName: ProfileDisplayName?
	var avatar: ProfileAvatar?
	var color: ProfileColor?
	var pronouns: ProfileText?
	var status: ProfileText?
	var homepage: ProfileHomepage?
	/// What a bot says it runs.
	var bot: ProfileText?

	var isEmpty: Bool {
		self == UserProfile()
	}

	/** Applies one key's value, or its removal for `nil`. Reports whether the
	 profile changed. A key this profile does not hold is ignored, and a value
	 that does not parse removes the key. */
	@discardableResult
	mutating func apply(key: String, value: String?) -> Bool {
		let before = self

		switch key {
		case MetadataKey.displayName: displayName = value.flatMap(ProfileDisplayName.init(wireValue:))
		case MetadataKey.avatar: avatar = value.flatMap(ProfileAvatar.init(wireValue:))
		case MetadataKey.color: color = value.flatMap(ProfileColor.init(wireValue:))
		case MetadataKey.pronouns: pronouns = value.flatMap(ProfileText.init(wireValue:))
		case MetadataKey.status: status = value.flatMap(ProfileText.init(wireValue:))
		case MetadataKey.homepage: homepage = value.flatMap(ProfileHomepage.init(wireValue:))
		case MetadataKey.bot: bot = value.flatMap(ProfileText.init(wireValue:))
		default: return false
		}

		return self != before
	}
}

/** The profile the user chose for themselves on one server.

 It is remembered in the server's configuration and set again on connect when
 the server's copy differs, for networks that forget metadata between
 sessions. It is not a secret. A key with no value means "not set". */
nonisolated struct ServerProfilePreference: Codable, Sendable, Hashable {
	var displayName: String?
	var avatar: String?
	var color: String?
	var pronouns: String?
	var status: String?
	var homepage: String?

	enum CodingKeys: String, CodingKey {
		case displayName
		case avatar
		case color
		case pronouns
		case status
		case homepage
	}

	init(
		displayName: String? = nil,
		avatar: String? = nil,
		color: String? = nil,
		pronouns: String? = nil,
		status: String? = nil,
		homepage: String? = nil
	) {
		self.displayName = displayName
		self.avatar = avatar
		self.color = color
		self.pronouns = pronouns
		self.status = status
		self.homepage = homepage
	}

	/// The value for one profile key.
	subscript(key: String) -> String? {
		get {
			switch key {
			case MetadataKey.displayName: displayName
			case MetadataKey.avatar: avatar
			case MetadataKey.color: color
			case MetadataKey.pronouns: pronouns
			case MetadataKey.status: status
			case MetadataKey.homepage: homepage
			default: nil
			}
		}
		set {
			switch key {
			case MetadataKey.displayName: displayName = newValue
			case MetadataKey.avatar: avatar = newValue
			case MetadataKey.color: color = newValue
			case MetadataKey.pronouns: pronouns = newValue
			case MetadataKey.status: status = newValue
			case MetadataKey.homepage: homepage = newValue
			default: break
			}
		}
	}
}
