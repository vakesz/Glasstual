// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A link in one of the schemes the application owns: `glasstual:`, `irc:`
/// and `ircs:`. All three are registered in the application's URL types.
nonisolated enum ApplicationLink: Equatable {
	case connect(IRCLink)
	case applicationAction(Action, source: URL)

	enum Action: Equatable, Sendable {
		case acknowledgements
		case applicationSupportFolder
		case customScriptsFolder
		case diagnosticReportsFolder
		case goto
		case supportChannel
		case testingChannel
		case unknown(String)

		/// Whether following the link reveals something on disk or connects to a
		/// server, which a link written by someone else must not do unasked.
		var requiresConfirmation: Bool {
			switch self {
			case .applicationSupportFolder, .customScriptsFolder, .diagnosticReportsFolder,
			     .supportChannel, .testingChannel:
				true
			case .acknowledgements, .goto, .unknown:
				false
			}
		}

		init(name: String) {
			switch name.lowercased() {
			case "acknowledgements", "contributors": self = .acknowledgements
			case "application-support-folder": self = .applicationSupportFolder
			case "custom-scripts-folder": self = .customScriptsFolder
			case "diagnostic-reports-folder": self = .diagnosticReportsFolder
			case "goto": self = .goto
			case "support-channel": self = .supportChannel
			case "testing-channel": self = .testingChannel
			default: self = .unknown(name)
			}
		}
	}

	/// The link that selects a conversation or server by its identifier, which
	/// `goto` resolves against the sidebar's rows. `nil` for an identifier that
	/// cannot sit in a URL path.
	static func conversationLink(identifier: String) -> String? { // nonisolated: pure
		guard let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
		      encoded.isEmpty == false, encoded.contains("/") == false
		else { return nil }
		return "glasstual://goto/" + encoded
	}

	/// Whether a `glasstual:` link a conversation shows has to be confirmed
	/// before it is followed. A link that does not parse only logs, so it opens
	/// as any other would.
	static func requiresConfirmation(_ url: URL) -> Bool { // nonisolated: pure
		guard case let .applicationAction(action, _) = parse(url.absoluteString) else { return false }
		return action.requiresConfirmation
	}

	static func parse(_ location: String) -> Self? { // nonisolated: pure
		guard location.isEmpty == false,
		      location.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
		      let components = URLComponents(string: location, encodingInvalidCharacters: false)
		else { return nil }

		guard components.scheme?.lowercased() == "glasstual" else {
			return IRCLink(components: components).map(Self.connect)
		}
		guard let host = components.percentEncodedHost?.removingPercentEncoding, host.isEmpty == false,
		      components.user == nil, components.password == nil,
		      let url = components.url
		else { return nil }
		return .applicationAction(Action(name: host), source: url)
	}
}
