// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension SessionWebRoute {
	/** The route web requests made for `session` take.

	 The password is the one the session's credentials hold, read the same way
	 `connect()` reads it and never from the keychain here. Before the session
	 has loaded its credentials there is none, and a proxy that needs one
	 refuses the request rather than the request going around it. */
	init(session: ServerSession) {
		let config = session.config
		self.init(
			proxyKind: config.proxyType,
			address: config.proxyAddress,
			port: config.proxyPort,
			username: config.proxyUsername,
			password: config.pendingProxyPassword.value(
				orStored: session.sessionCredentials.password(for: config.proxyPasswordKeychainItem)
			)
		)
	}
}
