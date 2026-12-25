// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** An `irc:` or `ircs:` link: a server, and what to open on it.

 The flags of the IRC URI draft may end the comma-separated list, as in
 `irc://host/chat,needkey`, and a channel key may follow as `?key=`. Anything
 else a link carries refuses it whole, because following half of a link would
 do something its author did not write. */
nonisolated struct IRCLink: Equatable, Sendable {
	/// What a link opens once connected.
	enum Target: Equatable, Sendable {
		case server
		case channels([String])
		case user(String)
	}

	let host: String
	let port: UInt16
	let isSecure: Bool
	let target: Target
	/// The key of the first channel, as in `/join #a,#b key`.
	let channelKey: String?
	/// The first channel has a key the link does not carry.
	let needsChannelKey: Bool
	let needsServerPassword: Bool

	/// The most channels one link may open.
	private static let maximumChannels = 5

	/// A word that ends the comma-separated list and says something about the
	/// rest of the link.
	private enum Flag: String {
		case needsSecurity = "needssl"
		case needsChannelKey = "needkey"
		case needsServerPassword = "needpass"
		case isUser = "isuser"
		case isChannel = "ischannel"
		/// Both describe the host, which is dialled the same either way.
		case isServer = "isserver"
		case isNetwork = "isnetwork"
	}

	/// `nil` unless `components` is an `irc:` or `ircs:` link that can be
	/// followed exactly as written.
	init?(components: URLComponents) {
		guard let scheme = components.scheme?.lowercased(), scheme == "irc" || scheme == "ircs",
		      components.user == nil, components.password == nil,
		      let host = Self.host(of: components),
		      var sections = Self.sections(of: components)
		else { return nil }

		var flags: Set<Flag> = []
		while let last = sections.last, let flag = Flag(rawValue: last.lowercased()) {
			flags.insert(flag)
			sections.removeLast()
		}
		sections.removeAll(where: \.isEmpty)

		guard let target = Self.target(named: sections, flags: flags) else { return nil }
		let key: String?
		if components.percentEncodedQuery == nil {
			key = nil
		} else {
			guard let value = Self.channelKey(in: components) else { return nil }
			key = value
		}
		if key != nil || flags.contains(.needsChannelKey) {
			guard case .channels = target else { return nil }
		}

		isSecure = scheme == "ircs" || flags.contains(.needsSecurity)
		let defaultPort = isSecure ? ConnectionDefaults.serverPortSecure : ConnectionDefaults.serverPort
		guard let port = UInt16(exactly: components.port ?? Int(defaultPort)), port > 0 else { return nil }
		self.host = host
		self.port = port
		self.target = target
		channelKey = key
		needsChannelKey = flags.contains(.needsChannelKey) && key == nil
		needsServerPassword = flags.contains(.needsServerPassword)
	}

	private static func host(of components: URLComponents) -> String? { // nonisolated: pure
		guard var host = components.percentEncodedHost?.removingPercentEncoding else { return nil }
		if host.hasPrefix("["), host.hasSuffix("]") {
			host = String(host.dropFirst().dropLast())
		}
		guard host.isValidInternetAddress, hasNoSeparators(host) else { return nil }
		return host.lowercased()
	}

	/// The decoded, comma-separated list after the host, from the path or from
	/// a fragment that stands for a channel written with a bare `#`.
	private static func sections(of components: URLComponents) -> [String]? { // nonisolated: pure
		let path = components.percentEncodedPath
		guard path.isEmpty || (path.hasPrefix("/") && path.dropFirst().contains("/") == false) else { return nil }

		let list: String
		if let fragment = components.percentEncodedFragment {
			guard path.isEmpty || path == "/" else { return nil }
			list = "#" + fragment
		} else {
			list = String(path.dropFirst())
		}

		var sections: [String] = []
		for encoded in list.split(separator: ",", omittingEmptySubsequences: false) {
			guard let decoded = String(encoded).removingPercentEncoding else { return nil }
			sections.append(decoded)
		}
		return sections
	}

	private static func target(named names: [String], flags: Set<Flag>) -> Target? { // nonisolated: pure
		if flags.contains(.isUser) {
			guard flags.contains(.isChannel) == false, names.count == 1, let nickname = names.first,
			      nickname.isChannelName == false, hasNoSeparators(nickname),
			      nickname.contains(where: { ",:!".contains($0) }) == false
			else { return nil }
			return .user(nickname)
		}

		var channels: [String] = []
		for name in names {
			guard hasNoSeparators(name), name.contains(where: { ",:".contains($0) }) == false else { return nil }
			let channel = name.first.map { "#&+!".contains($0) } == true ? name : "#\(name)"
			guard channel.count > 1 else { return nil }
			if channels.contains(where: { $0.caseInsensitiveCompare(channel) == .orderedSame }) == false {
				channels.append(channel)
			}
		}
		return channels.isEmpty ? .server : .channels(Array(channels.prefix(maximumChannels)))
	}

	/// The value of a query that is one `key=` and nothing else.
	private static func channelKey(in components: URLComponents) -> String? { // nonisolated: pure
		guard let items = components.percentEncodedQueryItems, items.count == 1, let item = items.first,
		      item.name.lowercased() == "key",
		      let key = item.value?.removingPercentEncoding,
		      key.isEmpty == false, hasNoSeparators(key), key.contains(",") == false
		else { return nil }
		return key
	}

	/// Whether `text` can sit in one IRC parameter.
	private static func hasNoSeparators(_ text: String) -> Bool { // nonisolated: pure
		text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
	}
}

nonisolated extension IRCLink {
	/// Connects, joins and shows what the link names. It is only made once the
	/// reader has agreed, or where an existing connection asks first.
	func connectionRequest(channelKey: String? = nil, serverPassword: String? = nil) -> ServerConnectionRequest {
		var request = ServerConnectionRequest(
			serverAddress: host,
			serverPort: port,
			serverPassword: serverPassword,
			connectSecurely: isSecure,
			channels: [],
			options: ServerConnectionOptions(
				connectWhenCreated: true,
				mergeConnectionIfPossible: true,
				selectFirstChannelAdded: true
			)
		)
		switch target {
		case .server:
			break
		case let .channels(names):
			request.channels = names
			request.channelKey = channelKey ?? self.channelKey
		case let .user(nickname):
			request.nickname = nickname
		}
		return request
	}
}
