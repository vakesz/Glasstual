// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension MenuGraph {
	/** The transcript's own menu, in the order of the system's text menus: look
	 the selection up, then Copy and Paste, then what belongs to this
	 application.

	 Change Nickname, Copy, Paste and View Logs are the same commands the menu
	 bar offers, placed here as well: the title, the key equivalent and the menu
	 they hang in are this table's, while the command and its rule are shared. */
	static let transcriptEntries: [Entry] = [
		.item(
			String(localized: .MainWindow.menuTranscriptLookUpInDictionary),
			.transcriptDictionary,
			#selector(MenuActionController.lookUpInDictionary(_:))
		),
		.item(
			SystemWebSearch.menuTitle,
			.webSearch,
			#selector(MenuActionController.searchWeb(_:))
		),
		.separator(),
		.item(String(localized: .MainWindow.menuEditCopy), .copy, #selector(NSText.copy(_:)), target: .responder, key: "c"),
		.item(String(localized: .MainWindow.menuEditPaste), .paste, #selector(MenuActionController.paste(_:)), key: "v"),
		.separator(),
		.item(
			String(localized: .MainWindow.menuQueryLogs),
			.viewConversationLogs,
			#selector(MenuActionController.openConversationLogs(_:)),
			key: "l",
			modifiers: [.command, .shift]
		),
		.item(String(localized: .MainWindow.menuBarChannel), .transcriptChannelMenu),
		.item(
			String(localized: .MainWindow.menuServerChangeNickname),
			.changeNickname,
			#selector(MenuActionController.showServerChangeNicknameSheet(_:))
		),
	]

	/** The commands a person reaches for most come first: writing to the
	 member and finding out who they are. Moderation follows, and the IRC
	 protocol submenus close the menu. */
	static let memberEntries: [Entry] = [
		.item(
			String(localized: .MainWindow.menuMemberPrivateMessage),
			.startDirectConversation,
			#selector(MenuActionController.memberStartDirectConversation(_:))
		),
		.item(
			String(localized: .MainWindow.menuMemberMessagePrivatelyInChannel),
			.messagePrivatelyInChannel,
			#selector(MenuActionController.memberMessagePrivatelyInChannel(_:))
		),
		.item(String(localized: .MainWindow.menuMemberWhois), .whois, #selector(MenuActionController.memberSendWhois(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberInviteTo), .inviteTo, #selector(MenuActionController.memberSendInvite(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberMute), .muteUser, #selector(MenuActionController.memberMute(_:))),
		.item(String(localized: .MainWindow.menuMemberUnmute), .unmuteUser, #selector(MenuActionController.memberUnmute(_:))),
		.item(String(localized: .MainWindow.menuMemberAddIgnore), .addIgnore, #selector(MenuActionController.memberAddIgnore(_:))),
		.item(
			String(localized: .MainWindow.menuMemberModifyIgnore),
			.modifyIgnore,
			#selector(MenuActionController.memberModifyIgnore(_:))
		),
		.item(
			String(localized: .MainWindow.menuMemberRemoveIgnore),
			.removeIgnore,
			#selector(MenuActionController.memberRemoveIgnore(_:))
		),
		.item(String(localized: .MainWindow.menuMemberChangeColor), .changeColor, #selector(MenuActionController.memberChangeColor(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberGiveOp), .giveOp, #selector(MenuActionController.memberModeGiveOp(_:))),
		.item(
			String(localized: .MainWindow.menuMemberGiveHalfop),
			.giveHalfop,
			#selector(MenuActionController.memberModeGiveHalfop(_:))
		),
		.item(String(localized: .MainWindow.menuMemberGiveVoice), .giveVoice, #selector(MenuActionController.memberModeGiveVoice(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberTakeOp), .takeOp, #selector(MenuActionController.memberModeTakeOp(_:))),
		.item(
			String(localized: .MainWindow.menuMemberTakeHalfop),
			.takeHalfop,
			#selector(MenuActionController.memberModeTakeHalfop(_:))
		),
		.item(String(localized: .MainWindow.menuMemberTakeVoice), .takeVoice, #selector(MenuActionController.memberModeTakeVoice(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberBan), .ban, #selector(MenuActionController.memberBanFromChannel(_:))),
		.item(
			String(localized: .MainWindow.menuMemberBanAccount),
			.banAccount,
			#selector(MenuActionController.memberBanAccountFromChannel(_:))
		),
		.item(String(localized: .MainWindow.menuMemberKick), .kick, #selector(MenuActionController.memberKickFromChannel(_:))),
		.item(
			String(localized: .MainWindow.menuMemberKickban),
			.kickban,
			#selector(MenuActionController.memberKickbanFromChannel(_:))
		),
		.separator(),
		.item(String(localized: .MainWindow.menuMemberCtcp), .ctcp, children: [
			.item(
				String(localized: .MainWindow.menuMemberSendFile),
				.ctcpSendFile,
				#selector(MenuActionController.memberSendFileRequest(_:))
			),
			.item(
				String(localized: .MainWindow.menuMemberSendFileSecurely),
				.ctcpSendFileSecurely,
				#selector(MenuActionController.memberSendFileSecurelyRequest(_:))
			),
			.separator(),
			.item(String(localized: .MainWindow.menuMemberCtcpPing), .ctcpPing, #selector(MenuActionController.memberSendCTCPPing(_:))),
			.item(String(localized: .MainWindow.menuMemberCtcpTime), .ctcpTime, #selector(MenuActionController.memberSendCTCPTime(_:))),
			.separator(),
			.item(
				String(localized: .MainWindow.menuMemberCtcpClientInfo),
				.ctcpClientInfo,
				#selector(MenuActionController.memberSendCTCPClientInfo(_:))
			),
			.item(
				String(localized: .MainWindow.menuMemberCtcpVersion),
				.ctcpVersion,
				#selector(MenuActionController.memberSendCTCPVersion(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuMemberCtcpFinger),
				.ctcpFinger,
				#selector(MenuActionController.memberSendCTCPFinger(_:))
			),
			.item(
				String(localized: .MainWindow.menuMemberCtcpUserInfo),
				.ctcpUserInfo,
				#selector(MenuActionController.memberSendCTCPUserinfo(_:))
			),
		]),
		.item(String(localized: .MainWindow.menuMemberIrcOperator), .ircOperator, children: [
			.item(
				String(localized: .MainWindow.menuMemberSetVirtualHost),
				.operatorSetVirtualHost,
				#selector(MenuActionController.memberSetVirtualHost(_:))
			),
			.separator(),
			.item(String(localized: .MainWindow.menuMemberKill), .operatorKill, #selector(MenuActionController.memberKillFromServer(_:))),
			.item(String(localized: .MainWindow.menuMemberShun), .operatorShun, #selector(MenuActionController.memberShunOnServer(_:))),
			.item(String(localized: .MainWindow.menuMemberGline), .operatorGline, #selector(MenuActionController.memberBanFromServer(_:))),
		]),
	]
}
