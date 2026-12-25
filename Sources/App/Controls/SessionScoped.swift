// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// A presentation whose lifetime follows one session: the window closes it when
/// that session goes away. Conformed to by sheets and by the two windows that
/// are also about one connection.
@MainActor
protocol SessionScoped: AnyObject {
	var sessionId: String? { get }
}

/// A presentation whose lifetime follows one channel, and through it one session.
@MainActor
protocol ChannelScoped: SessionScoped {
	var channelId: String? { get }
}
