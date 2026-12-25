// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// The windows a connection's account is set up in.
enum AccountWindow {
	/// The connection's properties, where its account name and password are.
	case signIn
	/// The sheet that creates an account on the server.
	case registration
}
