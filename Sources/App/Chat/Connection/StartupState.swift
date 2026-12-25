// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// State and deadlines belong to one connection attempt. Replacing this object
/// invalidates every delayed callback from that attempt.
final class StartupState {
	enum Commands { case pending, dispatching, settling, ready }
	enum Joining { case pending, scheduled, completed }

	/// What the network's services have made of the account this session
	/// identifies as.
	enum Authentication: Equatable {
		/// Nothing was sent and nothing is waited for.
		case pending
		/// An answer is awaited. `identificationSent` is false while something
		/// else, such as a bouncer, is expected to identify.
		case waiting(identificationSent: Bool)
		case confirmed
		/// No answer came in time, and the channels are joined without one.
		case timedOut(identificationSent: Bool)

		/// Whether services owe an answer to an identification already sent, so
		/// that a request for one is not answered with a second password.
		var identificationIsOutstanding: Bool {
			self == .waiting(identificationSent: true) || self == .timedOut(identificationSent: true)
		}

		/// Whether an answer may still arrive before the deadline.
		var isUnresolved: Bool {
			switch self {
			case .pending, .waiting: true
			case .confirmed, .timedOut: false
			}
		}

		var isTimedOut: Bool {
			if case .timedOut = self {
				return true
			}
			return false
		}
	}

	let identifier = UUID()
	var commands = Commands.pending
	var authentication = Authentication.pending
	var joining = Joining.pending
	var requiresAuthentication = false
	var credentialTask: Task<Void, Never>?
	/// Ends the wait for `CAP LS` when the server never answers it.
	var capabilityListingTask: Task<Void, Never>?
	var channelCredentialTasks: [KeychainItem: Task<Void, Never>] = [:]
	var settlingTask: Task<Void, Never>?
	var authenticationTimer: SessionTimer?

	var canJoin: Bool {
		commands == .ready && (!requiresAuthentication || !authentication.isUnresolved)
	}

	func cancel() {
		credentialTask?.cancel()
		capabilityListingTask?.cancel()
		channelCredentialTasks.values.forEach { $0.cancel() }
		settlingTask?.cancel()
		authenticationTimer?.stop()
		credentialTask = nil
		capabilityListingTask = nil
		channelCredentialTasks.removeAll()
		settlingTask = nil
		authenticationTimer = nil
	}

	isolated deinit {
		cancel()
	}
}
