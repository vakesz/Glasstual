// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The channel-list windows that are open, one per connection, and the session's
 report into them.

 `Chat/` must not depend on feature presentation, so it speaks to
 ``ChannelListPresenting`` and this answers. A reply only ever reaches a
 list that is already open: opening one is the single path that makes a session
 and asks the server for a listing. */
@MainActor
final class ServerChannelListWindowSessions: ChannelListPresenting {
	private let windows: KeyedWindowSessions<ServerChannelList>

	init(
		scenes: ApplicationScenes,
		restore: @escaping @MainActor (String) -> ServerSession?
	) {
		windows = KeyedWindowSessions(
			scenes: scenes,
			sceneID: ApplicationSceneID.serverChannelList,
			makeRestored: { ServerChannelList(session: $0) },
			restore: restore,
			onClose: { $0.close() }
		)
	}

	/** The channel list open for a session, if there is one.

	 Only a lookup. Protocol replies and the scene body both ask here, and a
	 lookup that made a missing list would send the server another `LIST` for
	 every row still arriving after the window closed. */
	func list(for sessionIdentifier: String) -> ServerChannelList? {
		windows.visible(key: sessionIdentifier)
	}

	/// The window has gone, so the session it was showing goes with it.
	func didClose(for sessionIdentifier: String) {
		windows.didClose(key: sessionIdentifier)
	}

	func openChannelList(for session: ServerSession) {
		let sessionIdentifier = session.uniqueIdentifier
		/* Refreshing stays between making the session and opening its window:
		 opening a list is the one path that asks the server for a listing, so
		 the ask goes out before the window appears. */
		windows.session(key: sessionIdentifier) { ServerChannelList(session: session) }.beginRefresh()
		windows.show(key: sessionIdentifier)
	}

	func closeChannelList(for session: ServerSession) {
		let sessionIdentifier = session.uniqueIdentifier
		didClose(for: sessionIdentifier)
		windows.dismiss(key: sessionIdentifier)
	}

	func channelListDidStart(for session: ServerSession) {
		list(for: session.uniqueIdentifier)?.receiveListStart()
	}

	func channelListDidReceive(channelNamed name: String, memberCount: UInt, topic: String?, for session: ServerSession) {
		list(for: session.uniqueIdentifier)?.addChannel(name, count: memberCount, topic: topic)
	}

	func channelListDidFinish(for session: ServerSession) {
		list(for: session.uniqueIdentifier)?.finishRefresh()
	}
}
