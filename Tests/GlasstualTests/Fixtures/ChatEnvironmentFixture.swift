// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual

/// A menu bar that raises no sheets.
@MainActor
final class InertMenuPresenter: MenuPresenting {
	func toggleMuteOnNotificationSoundsShortcut(on _: Bool) {}

	func showServerPropertiesSheet(for _: ServerSession, selection _: ServerPropertiesDestination) {}

	func showNicknameColorSheet(forNickname _: String) {}
}

/// A notification centre that records what the connection asked it to post
/// instead of asking the system for permission to post anything.
@MainActor
final class RecordingNotificationPresenter: UserNotificationPresenting {
	var areNotificationsDisabled = false
	/// Whether the next claim in a thread alerts. The burst policy itself is
	/// ``UserNotificationController``'s; a test drives the answer.
	var claimsAlert = true

	private(set) var posted: [PendingUserNotification] = []
	private(set) var claimedThreads: [String?] = []
	private(set) var attentionRequests = 0
	private(set) var playedSounds: [String] = []
	private(set) var announcements: [String] = []

	func claimsAlert(inThread thread: String?) -> Bool {
		claimedThreads.append(thread)

		return claimsAlert
	}

	func post(_ notification: PendingUserNotification) {
		posted.append(notification)
	}

	func announce(_ message: String) {
		announcements.append(message)
	}

	func requestUserAttention() {
		attentionRequests += 1
	}

	func playAlertSound(named name: String) {
		playedSounds.append(name)
	}
}

/// An application that is never terminating and never in ghost mode.
@MainActor
final class RecordingApplicationState: ApplicationStatePresenting {
	var ghostModeIsOn = false
	var applicationIsLaunched = true
	var applicationIsTerminating = false
	private(set) var sessionsFinishedTerminating = 0

	func noteSessionDidFinishTerminating() {
		sessionsFinishedTerminating += 1
	}
}

/** Owns the doubles a test session talks to. `ChatServices` holds them weakly,
 so something has to keep them alive for as long as the session does. */
@MainActor
final class ChatEnvironmentFixture {
	let output = RecordingSessionOutput()
	let menu = InertMenuPresenter()
	let applicationState = RecordingApplicationState()
	let notifications = RecordingNotificationPresenter()
	/// A chat session of this fixture's own, so channel creation works without the
	/// application's. `ChatServices` refers to it weakly; this keeps it alive.
	let chatSession: ChatSession
	private(set) var environment: ChatEnvironment

	/// Secure DCC pins, in memory so no test touches the user's file.
	let dccPeerCertificates = DCCPeerCertificateStore(fileURL: nil)

	/// Server approvals, in memory so no test touches the user's settings.
	let serverApprovals = ServerApprovalStore(stores: nil)

	/// `dccAddresses` finds no address unless a test supplies one, so no test
	/// asks a public service.
	init(
		settings: ChatSettings = .current(),
		dccAddresses: DCCAddressResolver = DCCAddressResolver(source: { nil })
	) {
		let services = ChatServices(
			output: output,
			sessionWindows: output,
			prompts: output,
			menu: menu,
			applicationState: applicationState,
			notifications: notifications,
			scrollback: TestAppServices.host.scrollback,
			serverApprovals: serverApprovals,
			dccIdentities: DCCLocalIdentityStore(storage: InMemoryDCCIdentityStorage()),
			dccPeerCertificates: dccPeerCertificates,
			dccAddresses: dccAddresses
		)
		environment = ChatEnvironment(settings: settings, services: services)
		/* The directory installs itself in the services it is given. */
		chatSession = ChatSession(environment: environment)
	}
}
