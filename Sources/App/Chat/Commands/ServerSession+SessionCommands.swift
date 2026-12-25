// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchSessionCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		var arguments = parsed.arguments
		switch command {
		case .conn:
			reconnect(toServerAddress: arguments.next().lowercased())

		case .sasl:
			sasl.perform(parsed)

		case .back:
			guard isLoggedIn else { return }
			for session in broadcastTargets(whenAllConnections: environment.settings.awayAllConnections) {
				session.toggleAwayStatus(false, withComment: nil)
			}

		case .away:
			guard isLoggedIn else { return }
			broadcastAwayStatus(comment: arguments.rest)

		case .autojoin:
			guard isLoggedIn else { return }
			performAutoJoin(initiatedByUser: true)

		case .nick:
			guard isConnected else { return }
			let nickname = arguments.next()
			guard requireArguments(nickname, for: parsed.command) else { return }
			for session in broadcastTargets(whenAllConnections: environment.settings.nickAllConnections) {
				session.changeNickname(nickname)
			}

		case .quit:
			guard isConnecting || isConnected else { return }
			if arguments.isEmpty {
				quit()
			} else {
				quit(withComment: arguments.rest)
			}

		case .server:
			guard requireArguments(arguments, for: parsed.command), let request = ServerConnectionRequest.parse(
				arguments.rest,
				channels: nil,
				options: ServerConnectionOptions(
					connectWhenCreated: true,
					mergeConnectionIfPossible: false,
					selectFirstChannelAdded: false
				)
			) else { return }
			environment.services.connectToServer(request)

		case .sslcontext:
			presentCertificateTrustInformation()

		default:
			assertHandled(command)
		}
	}

	/** `/conn [server]`: reconnects, moving to the endpoint the user named
	 first where they named one. A connection already up is quit and reconnected
	 from the disconnect callback, so the new endpoint is the one it comes back
	 on. */
	private func reconnect(toServerAddress serverAddress: String) {
		if serverAddress.isEmpty == false {
			guard serverAddress.isValidInternetAddress else {
				printDebugInformation(String(localized: .IRC.oneOrMoreArgumentsAreNot))
				return
			}
			endpoints.pending = connectCommandEndpoint(host: serverAddress)
		}
		if isConnecting || isConnected {
			addDisconnectCallback { [weak self] in self?.connect() }
			quit()
		} else {
			connect()
		}
	}

	/** Each connection measures the comment against its own `AWAYLEN`, inside
	 `toggleAwayStatus`, so that the menu item and the screen-sleep timer are
	 bounded the same way this command is. */
	private func broadcastAwayStatus(comment: String) {
		for session in broadcastTargets(whenAllConnections: environment.settings.awayAllConnections) {
			session.toggleAwayStatus(true, withComment: comment)
		}
	}

	func dispatchNotificationCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		var arguments = parsed.arguments
		switch command {
		case .mute:
			toggleNotificationSoundMute(true)

		case .unmute:
			toggleNotificationSoundMute(false)

		case .notifybubble:
			let notificationChannel = stringIsChannelName(arguments.rest)
				? findConversation(arguments.next())
				: nil
			guard requireArguments(arguments, for: parsed.command) else { return }
			environment.services.notifications?.post(PendingUserNotification(
				event: .addressBookMatch,
				title: ApplicationInfo.applicationName(),
				subtitle: nil,
				body: arguments.rest,
				payload: UserNotificationPayload(
					sessionIdentifier: uniqueIdentifier,
					conversationIdentifier: notificationChannel?.uniqueIdentifier
				),
				playsSound: false
			))

		case .notifysound:
			let sound = arguments.next()
			guard requireArguments(sound, for: parsed.command) else { return }
			environment.services.notifications?.playAlertSound(named: sound)

		default:
			assertHandled(command)
		}
	}

	private func toggleNotificationSoundMute(_ muted: Bool) {
		let alreadyInState = environment.settings.soundIsMuted == muted
		guard alreadyInState == false else {
			printDebugInformation(muted ? String(localized: .IRC.soundIsAlreadyMuted) : String(localized: .IRC.soundIsNotMuted))
			return
		}
		printDebugInformation(muted ? String(localized: .IRC.soundHasBeenMuted) : String(localized: .IRC.soundIsNoLongerMuted))
		menu?.toggleMuteOnNotificationSoundsShortcut(on: muted)
	}
}
