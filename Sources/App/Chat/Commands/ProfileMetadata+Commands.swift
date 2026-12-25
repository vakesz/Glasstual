// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// What `/metadata` was asked to do.
nonisolated struct MetadataCommandRequest: Equatable {
	/// `*` for the user.
	let target: String
	let subcommand: MetadataSubcommand
	/// The keys `get`, `sub` and `unsub` name, or the one key `set` names.
	let keys: [String]
	/// The value `set` sends; `nil` removes the key.
	let value: String?

	/** Reads `/metadata [target] <subcommand> [arguments]`.

	 A first word that is a subcommand targets the user. The value of `set` is
	 the rest of the line; `""` sets the empty value, and nothing removes the
	 key. `nil` when the line names no subcommand. */
	init?(arguments: String) {
		var tokenizer = CommandTokenizer(arguments)
		let first = tokenizer.nextToken()

		if let subcommand = MetadataSubcommand(rawValue: first.lowercased()) {
			target = "*"
			self.subcommand = subcommand
		} else {
			guard first.isEmpty == false,
			      let subcommand = MetadataSubcommand(rawValue: tokenizer.nextToken().lowercased())
			else { return nil }
			target = first
			self.subcommand = subcommand
		}

		if subcommand == .set {
			let key = tokenizer.nextToken()
			let rest = String(tokenizer.remainder)
			keys = key.isEmpty ? [] : [key]
			value = rest.isEmpty ? nil : (rest == "\"\"" ? "" : rest)
		} else {
			var keys: [String] = []
			while case let key = tokenizer.nextToken(), key.isEmpty == false {
				keys.append(key)
			}
			self.keys = keys
			value = nil
		}
	}
}

extension ProfileMetadata {
	/// Carries out `/metadata`.
	func perform(_ parsed: ParsedUserCommand) {
		guard let host else { return }

		let arguments = parsed.arguments.rest

		guard arguments.isEmpty == false else {
			host.printInvalidSyntaxMessage(for: parsed.command)
			printOwnProfileSummary(on: host)
			return
		}

		guard let request = MetadataCommandRequest(arguments: arguments) else {
			host.printInvalidSyntaxMessage(for: parsed.command)
			return
		}

		guard host.canSendMetadata else {
			host.printDebugInformation(toConsole: String(localized: .Metadata.unsupported))
			return
		}

		if let invalid = request.keys.first(where: { MetadataKey.isValid($0) == false }) {
			host.printDebugInformation(
				toConsole: String(localized: .Metadata.invalidKey(ControlCharacterDisposition.singleLine(invalid)))
			)
			return
		}

		perform(request, command: parsed.command, on: host)
	}

	private func perform(_ request: MetadataCommandRequest, command: String, on host: any MetadataHost) {
		let isOwn = host.metadataTargetKey(request.target) == "*"

		switch request.subcommand {
		case .get, .sub, .unsub:
			guard request.keys.isEmpty == false else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			if request.subcommand == .sub, let maximum = host.offeredMetadata.maximumSubscriptions,
			   subscribed.union(request.keys).count > maximum
			{
				host.printDebugInformation(toConsole: String(localized: .Metadata.tooManySubscriptions(maximum)))
				return
			}
			if request.subcommand == .get {
				queries.send(.get, target: request.target, arguments: request.keys, printsOutput: true)
			} else {
				host.send(.metadata, arguments: ["*", request.subcommand.wireName] + request.keys)
			}
		case .list, .sync:
			queries.send(request.subcommand, target: request.target, printsOutput: true)
		case .subs:
			queries.send(.subs, target: "*", printsOutput: true)
		case .clear:
			if isOwn {
				clearOwnValues { [weak host] failure in
					host?.printDebugInformation(toConsole: failure?.localizedDescription
						?? String(localized: .Metadata.profileCleared))
				}
			} else {
				queries.send(.clear, target: request.target, printsOutput: true)
			}
		case .set:
			guard let key = request.keys.first else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			if isOwn {
				setOwnValue(request.value, forKey: key) { [weak host] outcome in
					host?.printDebugInformation(toConsole: Self.text(for: outcome, key: key))
				}
			} else {
				queries.send(
					.set, target: request.target, arguments: [key] + (request.value.map { [$0] } ?? []), printsOutput: true
				)
			}
		}
	}

	private static func text(for outcome: MetadataSetOutcome, key: String) -> String {
		switch outcome {
		case let .stored(value): MetadataEntryText.line(key: key, visibility: nil, value: value)
		case let .rateLimited(retryAfter): String(localized: .Metadata.rateLimitedRetrying(retryAfter))
		case let .failed(failure): failure.localizedDescription
		}
	}

	/// What `/metadata` alone prints after its syntax: the user's own profile.
	private func printOwnProfileSummary(on host: any MetadataHost) {
		guard host.isCapabilityEnabled(.metadata) else {
			host.printDebugInformation(toConsole: String(localized: .Metadata.unsupported))
			return
		}

		let values = ownWireValues.filter { MetadataKey.profileKeys.contains($0.key) }
		guard values.isEmpty == false else {
			host.printDebugInformation(toConsole: String(localized: .Metadata.noMetadata))
			return
		}

		for key in MetadataKey.profileKeys {
			guard let value = values[key] else { continue }
			host.printDebugInformation(toConsole: MetadataEntryText.line(key: key, visibility: nil, value: value))
		}
	}
}
