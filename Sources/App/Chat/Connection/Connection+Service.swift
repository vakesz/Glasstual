// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

private nonisolated let connectionServiceLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "Connection"
)

/// The XPC connection to the service that owns the socket.
extension Connection {
	/// Starts the connection service, unless one is already running.
	func warmProcessIfNeeded() {
		guard serviceConnection == nil else { return }

		connectionServiceLogger.debug("Warming IRC connection service")
		let connection = makeService()
		connection.remoteObjectInterface = RemoteConnectionInterface.server()
		connection.exportedInterface = RemoteConnectionInterface.client()
		connection.exportedObject = callbackReceiver
		let events = eventContinuation
		connection.interruptionHandler = {
			events.yield(.serviceInterrupted)
			connectionServiceLogger.info("IRC connection service interrupted")
		}
		connection.invalidationHandler = {
			events.yield(.serviceInvalidated)
			connectionServiceLogger.info("IRC connection service invalidated")
		}
		connection.resume()
		serviceConnection = connection
	}

	func invalidateProcess() {
		guard let serviceConnection else { return }
		connectionServiceLogger.debug("Invalidating IRC connection service")
		serviceConnection.invalidate()
		self.serviceConnection = nil
	}

	/// The host, as far as anything on this side of the boundary sees it. The
	/// outgoing-line and trust-prompt files talk to the service through this.
	func remoteObjectProxy(
		errorHandler: ((Error) -> Void)? = nil
	) -> RemoteConnectionServerProtocol? {
		serviceConnection?.remoteObjectProxyWithErrorHandler { error in
			connectionServiceLogger.error("IRC connection service error: \(error.localizedDescription, privacy: .public)")
			errorHandler?(error)
		} as? RemoteConnectionServerProtocol
	}

	func handleServiceInvalidation(trigger: ConnectionTermination.Trigger) {
		if isDisconnecting {
			didDisconnect(with: nil, trigger: trigger)
		} else {
			let error = NSError(
				domain: connectionErrorDomain,
				code: Int(ConnectionErrorCode.other.rawValue),
				userInfo: [NSLocalizedDescriptionKey: String(localized: .IRC.connectionServiceClosedUnexpectedly)]
			)
			didDisconnect(with: error, trigger: trigger)
		}
	}
}
