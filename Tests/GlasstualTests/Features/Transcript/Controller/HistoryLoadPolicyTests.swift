// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

struct HistoryLoadPolicyTests {
	private nonisolated static let policies: [HistoryLoadPolicy] = {
		let flags = [false, true]
		var all: [HistoryLoadPolicy] = []
		for firstLoad in flags {
			for reload in flags {
				for console in flags {
					for directChat in flags {
						for direct in flags {
							for remembers in flags {
								all.append(HistoryLoadPolicy(
									firstLoad: firstLoad,
									reloadsScrollbackOnLaunch: reload,
									isConsole: console,
									isDirectChat: directChat,
									isDirect: direct,
									remembersDirectConversations: remembers
								))
							}
						}
					}
				}
			}
		}
		return all
	}()

	@Test("The first load follows the reload setting and remembers direct conversations only when asked", arguments: [
		(reload: false, direct: false, remembers: true, expected: false),
		(reload: true, direct: false, remembers: false, expected: true),
		(reload: true, direct: true, remembers: false, expected: false),
		(reload: true, direct: true, remembers: true, expected: true),
	])
	func firstLoad(reload: Bool, direct: Bool, remembers: Bool, expected: Bool) {
		let policy = HistoryLoadPolicy(
			firstLoad: true,
			reloadsScrollbackOnLaunch: reload,
			isConsole: false,
			isDirectChat: false,
			isDirect: direct,
			remembersDirectConversations: remembers
		)

		#expect(policy.includesStoredHistory == expected)
	}

	@Test("A console and a direct chat never replay stored history")
	func consoleAndDirectChatNeverReplay() {
		for policy in Self.policies where policy.isConsole || policy.isDirectChat {
			#expect(!policy.includesStoredHistory)
		}
	}

	@Test("Later reloads ignore the launch settings")
	func laterReloadsIgnoreLaunchSettings() {
		for policy in Self.policies where !policy.firstLoad && !policy.isConsole && !policy.isDirectChat {
			#expect(policy.includesStoredHistory)
		}
	}
}
