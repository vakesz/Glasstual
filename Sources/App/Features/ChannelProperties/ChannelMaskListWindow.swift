// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import IRCProtocol
import Observation

/** The access-list window, and the list it is showing.

 There is one window, and opening another list replaces what it shows. The scene
 root reads the session through this observable value, so a replacement redraws
 the window that is already up. */
@MainActor
@Observable
final class ChannelMaskListWindow {
	private(set) var current: ChannelMaskListSession?

	@ObservationIgnored private let scenes: ApplicationScenes

	init(scenes: ApplicationScenes) {
		self.scenes = scenes
	}

	/** Opens one channel's access list and asks the server for it, replacing
	 whatever the window was showing.

	 A window rather than a sheet, so the channel the list is about can be read
	 and typed into while its entries are being looked over. */
	func open(maskKind: ChannelMaskKind, in channel: Conversation) {
		guard let session = ChannelMaskListSession(maskKind: maskKind, in: channel) else { return }
		current?.close()
		current = session
		session.updateList()
		scenes.open(ApplicationSceneID.channelMaskList)
	}

	func didClose() {
		current?.close()
		current = nil
	}

	/// Offers a refused change to the open list. `true` when it was this list's.
	func receiveRefusal(session: ServerSession, channelName: String, numeric: UInt, text: String) -> Bool {
		current?.receiveRefusal(session: session, channelName: channelName, numeric: numeric, text: text) ?? false
	}

	/// Closes the list when the channel or connection it is about goes away.
	func close(matching isStale: (ChannelMaskListSession) -> Bool) {
		guard let session = current, isStale(session) else { return }
		session.close()
		current = nil
		scenes.dismiss(ApplicationSceneID.channelMaskList)
	}
}
