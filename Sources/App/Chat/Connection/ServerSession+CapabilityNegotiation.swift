// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

private let negotiationLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "CapabilityNegotiation"
)

extension ServerSession {
	func resetCapabilityNegotiation() {
		capabilityNegotiation.reset()
		sasl.capabilitiesDidReset()
		failPendingDeliveriesForDisconnect()
		SessionCapabilitiesDidChange(subject: self).post()
	}

	/// What the server has offered that can be asked for right now: the session
	/// implements it, the user leaves it on, the server has not refused or
	/// withdrawn it, and every dependency it names is already acknowledged.
	private func eligibleCapabilityRequests() -> [String] {
		let offer = capabilityNegotiation.requestableOffer
		let requestable = CapabilityRegistry.defaultRegistry.capabilitiesToRequest(
			fromOffered: offer,
			settings: environment.settings,
			enabledCapabilities: capabilities
		)

		return requestable.compactMap { capability in
			let name = capability.name

			guard mayRequestBouncerCapability(named: name),
			      capabilityNegotiation.isAcknowledged(name) == false,
			      capabilityNegotiation.isOutstanding(name) == false,
			      capabilityNegotiation.isWithdrawn(name) == false,
			      CapabilityRegistry.defaultRegistry.dependenciesSatisfied(for: capability, by: capabilities)
			else {
				return nil
			}

			/* Asking whether SASL can be requested is a question, not a place to
			 pick the mechanism: this runs again on every `CAP NEW` and `CAP DEL`,
			 and choosing here would replace the mechanism of an exchange already
			 in flight. The choice is made once, on the ACK. */
			/* Registering an account and signing in to an older one on the same
			 connection contradict each other. */
			if capability.negotiation == .sasl, accountRegistration.stage.isIdle == false {
				return nil
			}

			if capability.negotiation == .sasl {
				let offered = offer[name] ?? []
				let mechanism = sasl.nextMechanism(from: offered)
				/* Said only when `PLAIN` is what was left out and nothing else will
				 log in: a password SCRAM never sends in clear was not withheld. */
				if mechanism == nil, config.usesSASL,
				   saslAvailability(of: .plain) == .unavailable(.clearTextNotPermitted),
				   offered.isEmpty || SASLPolicy.knownMechanisms(in: offered).contains(.plain)
				{
					reportWithheldCredentials()
				}
				guard mechanism != nil else {
					return nil
				}
			}

			/* `name` matched the offer exactly — capability names are
			 case-sensitive — so it is already the spelling to echo back. */
			return name
		}
	}

	/** Sends every request the negotiation is ready for, then closes it.

	 The requests go out together rather than one at a time: a server that
	 never answers one of them cannot hold the rest of the negotiation, and the
	 answers are matched back by name as they arrive. `CAP END` follows once
	 nothing is outstanding and nothing else is eligible, which is also what a
	 `NAK` or a `CAP DEL` of the last outstanding request brings about. */
	func advanceCapabilityNegotiation() {
		guard capabilityNegotiation.isPaused == false,
		      capabilityNegotiation.isCollectingList == false
		else {
			return
		}

		let eligible = eligibleCapabilityRequests()

		for group in capabilityNegotiation.planRequests(eligible: eligible) {
			sendCapability("REQ", data: group.joined(separator: " "))
		}

		guard capabilityNegotiation.outstandingRequests.isEmpty,
		      isLoggedIn == false, capabilityNegotiation.endSent == false
		else {
			return
		}

		capabilityNegotiation.endSent = true
		socket?.config.diagnostics?.record(.capabilitiesCompleted)
		sendPreAwayIfNeeded()
		guard bindToBouncerNetworkIfNeeded() else { return }
		sendCapability("END", data: nil)
	}

	private var awayMessageForRegistration: String? {
		guard connectType == .reconnect || connectType == .retry else {
			return nil
		}

		return away.message
	}

	private func sendPreAwayIfNeeded() {
		guard isCapabilityEnabled(.preAway), let awayMessageForRegistration else {
			return
		}

		send(.away, arguments: [awayMessageForRegistration])
	}

	/// Says again that the user is away, where the server could not be told
	/// before registration finished.
	func resendAwayAfterRegistration() {
		guard isCapabilityEnabled(.preAway) == false, let awayMessageForRegistration else { return }
		send(.away, arguments: [awayMessageForRegistration])
	}

	/// Holds `CAP END` back for `reason` until ``resumeCapabilityNegotiation(_:)``
	/// lifts it. Other reasons are held and lifted independently.
	func pauseCapabilityNegotiation(_ reason: CapabilityNegotiationHolds) {
		capabilityNegotiation.holds.insert(reason)
	}

	/// Lifts the hold for `reason`, and advances once nothing holds anymore.
	func resumeCapabilityNegotiation(_ reason: CapabilityNegotiationHolds) {
		capabilityNegotiation.holds.remove(reason)
		advanceCapabilityNegotiation()
	}

	private func toggleCapability(_ capabilityString: String, enabled initialValue: Bool) {
		var enabled = initialValue
		var capabilityString = capabilityString

		if capabilityString.hasPrefix("-") {
			capabilityString.removeFirst()
			enabled = false
		}

		guard let name = CapabilityRegistry.parseCapabilityList(capabilityString).keys.first
		else {
			return
		}

		let identifier = CapabilityRegistry.defaultRegistry.capability(named: name)?.identifier
		let isSASL = identifier == .saslGeneric

		if enabled {
			guard capabilityNegotiation.acknowledge(name) else { return }
			requestISupportBeforeRegistration(acknowledging: name)
		} else {
			capabilityNegotiation.revoke(name)
			if isSASL {
				sasl.capabilityRevoked()
			}
		}

		/* The ACK is where the mechanism is chosen, and only while nothing is
		 mid-exchange: a `CAP NEW sasl` arriving during an in-flight SCRAM would
		 otherwise replace the mechanism the exchange is already speaking. */
		if enabled, isSASL, isLoggedIn, sasl.isNegotiating == false {
			sasl.receivedAcknowledgementAfterRegistration()
		} else if enabled, isSASL, sasl.isNegotiating == false,
		          sasl.selectMechanism(fromOffered: capabilityNegotiation.offeredCapabilities[name] ?? []),
		          sasl.startExchange()
		{
			pauseCapabilityNegotiation(.sasl)
		}

		if identifier == .accountRegistration {
			accountRegistration.capabilityChanged(enabled: enabled)
		} else if identifier == .metadata {
			metadata.capabilityChanged(enabled: enabled)
		}

		SessionCapabilitiesDidChange(subject: self).post()
	}

	/** `draft/extended-isupport`: once acknowledged before registration, ask for
	 the whole ISUPPORT list. This runs before the negotiation advances, so the
	 request goes out ahead of `CAP END`. After registration the 005 lines
	 arrive anyway, so nothing is asked. */
	private func requestISupportBeforeRegistration(acknowledging name: String) {
		guard CapabilityRegistry.defaultRegistry.capability(named: name)?.identifier == .extendedISupport,
		      isLoggedIn == false, capabilityNegotiation.sentISupportRequest == false
		else { return }
		capabilityNegotiation.sentISupportRequest = true
		send(.isupport, arguments: [])
	}

	/** Matches an `ACK` or `NAK` back to the outstanding requests it names.

	 A `CAP REQ` is all or nothing: the server refuses the whole line when it
	 will not grant any one name on it. A refused line of several names says
	 nothing about which of them was the problem, so each is asked for again on
	 a line of its own, and only a name refused alone is taken as refused. */
	private func receiveCapabilityAnswer(_ actions: String, accepted: Bool) {
		for step in capabilityNegotiation.answer(actions, accepted: accepted) {
			switch step {
			case let .acknowledged(token, name, negated):
				toggleCapability(token, enabled: true)
				if negated {
					capabilityNegotiation.refuse(name)
				}
			case .requestedAlone:
				// The state already recorded the name to ask for alone.
				break
			case let .refused(name):
				if name == "sasl" {
					sasl.capabilityRequestFailed()
				}
			}
		}
	}

	func handleCapabilityOrAuthenticationRequest(_ message: Message) {
		guard message.params.isEmpty == false else {
			return
		}

		switch message.remoteCommand {
		case .cap:
			handleCapabilitySubcommand(message)
		case .authenticate:
			sasl.receiveAuthenticate(message.param(at: 0))
		default:
			break
		}

		applyMessageRules(to: message)
	}

	private func handleCapabilitySubcommand(_ message: Message) {
		let actions = message.sequence(2)

		switch message.param(at: 1).uppercased() {
		case "LS":
			guard receiveCapabilityListing(message) else { return }
			// The connection stays as it is, so the password goes out ahead of any request.
			releaseHeldRegistration()
		case "ACK":
			receiveCapabilityAnswer(actions, accepted: true)
		case "NAK":
			receiveCapabilityAnswer(actions, accepted: false)
		case "DEL":
			receiveCapabilityWithdrawal(actions)
		case "NEW":
			guard receiveCapabilityAdvertisement(actions) else { return }
		default:
			break
		}

		advanceCapabilityNegotiation()
	}

	/** Takes one line of a `CAP LS`, reporting whether negotiation may advance.

	 With version 302 the server may split the advertisement over several
	 lines, marking every line but the last with a lone `*`; nothing may be
	 requested until the last one lands. An advertisement that grows past the
	 ceiling is dropped whole and negotiation ends, which is also a complete
	 listing as far as the caller is concerned. A complete listing that upgrades
	 to TLS abandons this connection, and nothing more is negotiated on it. */
	private func receiveCapabilityListing(_ message: Message) -> Bool {
		let moreToCome = message.param(at: 2) == "*"
		let actions = moreToCome ? message.sequence(3) : message.sequence(2)

		switch capabilityNegotiation.offerListing(
			CapabilityRegistry.parseCapabilityList(actions),
			moreToCome: moreToCome
		) {
		case .discarded:
			negotiationLogger.error("Ended negotiation: CAP LS offered more capabilities than the limit")
			return true
		case .collecting:
			return false
		case let .complete(offered):
			return handleSTSCapability(from: offered) == false
		}
	}

	/// `CAP DEL`: the capability stops being available at once, and a request
	/// still waiting for its answer will never get one, so the withdrawal
	/// stands in for the refusal.
	private func receiveCapabilityWithdrawal(_ actions: String) {
		for name in CapabilityRegistry.parseCapabilityList(actions).keys {
			capabilityNegotiation.withdraw(name)
			toggleCapability(name, enabled: false)
			/* A sign-in waiting on `CAP REQ sasl` loses its answer: the late
			 ACK is refused once the name is withdrawn. */
			if name == "sasl" {
				sasl.capabilityRequestFailed()
			}
		}
	}

	/// `CAP NEW`: an advertisement made after the initial listing. It is
	/// requested the same way, but without reopening registration. Reports
	/// whether negotiation may advance, which an upgrade to TLS forbids.
	private func receiveCapabilityAdvertisement(_ actions: String) -> Bool {
		let offered = CapabilityRegistry.parseCapabilityList(actions)
		let merged = capabilityNegotiation.mergeAdvertisement(offered)

		if let saslChange = merged.saslChange {
			sasl.offerChanged(from: saslChange.from, to: saslChange.to)
		}

		return handleSTSCapability(from: offered) == false
	}
}
