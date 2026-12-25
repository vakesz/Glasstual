// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** Everything the window edits that Save writes: the configuration, and the
 fields that are edited as text.

 Secrets are not here. Their stored values are read after the window opens, so
 the model tracks them by whether they were typed into. */
struct ServerPropertiesDraft: Equatable {
	var config: ServerConfig
	/// The primary endpoint's address, or the name of the network it belongs to.
	var serverAddress: String
	var serverPort: String
	var proxyAddress: String
	var proxyPort: String
	var proxyUsername: String
	var alternateNicknames: String
	var connectCommands: String

	init(config: ServerConfig, networkList: NetworkList) {
		self.config = config
		serverAddress = ""
		serverPort = ""
		proxyAddress = config.proxyAddress ?? ""
		proxyPort = String(config.proxyPort)
		proxyUsername = config.proxyUsername ?? ""
		alternateNicknames = config.alternateNicknames.joined(separator: " ")
		connectCommands = config.loginCommands.joined(separator: "\n")
		showPrimaryServer(networkList: networkList)
	}

	/// Shows the primary endpoint's address and port in their fields.
	mutating func showPrimaryServer(networkList: NetworkList) {
		let primary = config.serverList.first
		let address = primary?.serverAddress ?? ""
		serverAddress = networkList.network(withServerAddress: address)?.networkName ?? address
		serverPort = String(primary?.serverPort ?? ConnectionDefaults.serverPort)
	}

	/// The configuration the fields describe, with `primary` as its first
	/// endpoint. Validation comes first: an unreadable port falls back to a
	/// default here.
	func submittedConfig(primaryServer primary: ServerEndpoint) -> ServerConfig {
		var result = config
		result.replacePrimaryServer(with: primary)
		result.nickname = config.nickname.firstToken
		result.awayNickname = (config.awayNickname?.firstToken ?? "").nonEmpty
		result.username = config.username.firstToken
		result.ctcpVersionReply = (config.ctcpVersionReply?.trimmed ?? "").nonEmpty
		result.alternateNicknames = Self.uniqueNonempty(alternateNicknames.components(separatedBy: .whitespaces))
		result.proxyAddress = proxyAddress.firstToken.lowercased().nonEmpty
		result.proxyPort = UInt16(proxyPort) ?? ConnectionDefaults.proxyPort
		result.proxyUsername = proxyUsername.firstToken.nonEmpty
		result.loginCommands = connectCommands.components(separatedBy: .newlines)
			.map(\.trimmed).filter { !$0.isEmpty }
		return result
	}

	private static func uniqueNonempty(_ values: [String]) -> [String] {
		var seen = Set<String>()
		return values.filter { !$0.isEmpty && seen.insert($0).inserted }
	}
}

extension ServerConfig {
	/// Puts `server` first in the endpoint list, whether or not there was one
	/// to replace.
	mutating func replacePrimaryServer(with server: ServerEndpoint) {
		if serverList.isEmpty {
			serverList.append(server)
		} else {
			serverList[0] = server
		}
	}
}
