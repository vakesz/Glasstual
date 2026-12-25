// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Member list user information")
struct MemberListUserInfoTests {
	private func presentation(_ session: TestServerSession) -> ServerProfilePresentation {
		ServerProfilePresentation(
			session: session, conversation: nil, nicknames: ["Ada"], inlineMediaDefault: false,
			images: RemoteImageStore(configuration: .avatars)
		)
	}

	@Test("Available user fields are presented without changing their meaning")
	func contentPresentsAvailableFields() {
		var user = User(nickname: "Ada")
		user.username = "ada"
		user.address = "example.test"
		user.realName = "Ada Lovelace"
		user.account = "ada-account"
		user.isAway = true
		user.isBot = true

		let content = MemberListUserInfoContent(
			member: Member(user: user),
			privileges: "Operator"
		)

		#expect(content.nickname == "Ada")
		#expect(content.username == "ada")
		#expect(String(content.address.characters) == "example.test")
		#expect(String(content.realName.characters) == "Ada Lovelace")
		#expect(content.account == "ada-account")
		#expect(content.awayStatus == MemberListUserInfoContent.awayStatus(isAway: true))
		#expect(content.privileges == "Operator (\(String(localized: .MemberList.botCaption)))")
	}

	@Test("Away text and profile details are shown beside the real nickname")
	func contentPresentsAwayTextAndProfile() throws {
		var user = User(nickname: "Ada")
		user.markAsAway(wireText: "At lunch")
		user.profile.apply(key: "display-name", value: "Grace")
		user.profile.apply(key: "pronouns", value: "she/her")
		user.profile.apply(key: "homepage", value: "https://example.org/ada")
		let member = Member(user: user)

		let shown = try MemberListUserInfoContent(
			member: member, privileges: "",
			profile: MemberRowProfile(user, presentation: presentation(makeMetadataSession()))
		)
		#expect(shown.nickname == "Ada")
		#expect(shown.profile.displayName == "Grace")
		#expect(shown.awayText == "At lunch")
		#expect(shown.profile.details.pronouns?.text == "she/her")
		#expect(shown.profile.details.homepage?.host == "example.org")

		let hidden = try MemberListUserInfoContent(
			member: member, privileges: "",
			profile: MemberRowProfile(user, presentation: presentation(makeMetadataSession(showsServerProfiles: false)))
		)
		#expect(hidden.profile.details.isEmpty)
		#expect(hidden.awayText == "At lunch")
	}

	@Test("Missing identity fields use the feature-owned fallback labels")
	func contentUsesFallbackLabels() {
		let content = MemberListUserInfoContent(
			member: Member(user: User(nickname: "Guest")),
			privileges: ""
		)

		#expect(content.awayText == nil)
		#expect(content.username == String(localized: .MemberList.informationUnavailable))
		#expect(String(content.address.characters) == String(localized: .MemberList.informationUnavailable))
		#expect(String(content.realName.characters) == String(localized: .MemberList.informationUnavailable))
		#expect(content.account == String(localized: .MemberList.notLoggedIn))
		#expect(content.awayStatus == MemberListUserInfoContent.awayStatus(isAway: false))
	}
}
