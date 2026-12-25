// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Session messages")
struct SessionMessagesTests {
	@Test("A nickname change carries both spellings to observers of that session only")
	func nicknameChangeCarriesBothNicknames() {
		let center = NotificationCenter()
		let session = TestServerSession()
		let otherSession = TestServerSession()
		var received: [ServerSessionNicknameChanged] = []
		let token = center.addObserver(of: session, for: ServerSessionNicknameChanged.self) { message in
			received.append(message)
		}
		defer { center.removeObserver(token) }

		ServerSessionNicknameChanged(subject: otherSession, oldNickname: "x", newNickname: "y").post(on: center)
		ServerSessionNicknameChanged(subject: session, oldNickname: "old", newNickname: "new").post(on: center)

		#expect(received.count == 1)
		#expect(received.first?.subject === session)
		#expect(received.first?.oldNickname == "old")
		#expect(received.first?.newNickname == "new")
	}
}
