// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

private let sojuLogger = Logger(subsystem: LogSubsystem.current, category: "BouncerNetworks")

/** soju's `soju.im/bouncer-networks`.

 One bouncer account owns several upstream networks. The connection the user
 configured, the parent, asks for them and reports each to the chat session,
 which keeps a connection of its own for every one. Those connections send
 `BOUNCER BIND` before registration ends so the bouncer attaches them to their
 network instead of offering them the account's listing. */
extension ServerSession {
	// MARK: - State

	/// Whether this connection is bound to one network of a bouncer account.
	var isBouncerNetwork: Bool {
		config.bouncerNetwork != nil
	}

	/// Whether this connection may list and manage the account's networks: it
	/// is not itself a network, and the user leaves discovery on.
	var bouncerDiscoveryIsEnabled: Bool {
		config.bouncerNetwork == nil && config.bouncerDiscoversNetworks
	}

	/// Whether the bouncer has accepted the capability and a command could be sent.
	var canManageBouncerNetworks: Bool {
		bouncerDiscoveryIsEnabled && isLoggedIn && isCapabilityEnabled(.bouncerNetworks)
	}

	/** Whether this connection may ask for the capability `name`, as far as
	 soju's extension is concerned.

	 A network connection needs the capability itself to send `BIND`, and never
	 the notifications: they are about the account's listing. An account whose
	 owner switched discovery off asks for neither. */
	func mayRequestBouncerCapability(named name: String) -> Bool {
		switch name {
		case "soju.im/bouncer-networks": isBouncerNetwork || bouncerDiscoveryIsEnabled
		case "soju.im/bouncer-networks-notify": bouncerDiscoveryIsEnabled
		default: true
		}
	}

	// MARK: - Binding

	/** Attaches a network connection to its network, and says whether
	 registration may end.

	 Called just before `CAP END`: the bouncer decides which network a
	 connection serves while it is registering, so a bind sent afterwards would
	 come too late. A network connection that cannot bind would register as the
	 account and put its messages in the wrong place, so it is closed instead. */
	func bindToBouncerNetworkIfNeeded() -> Bool {
		guard let binding = config.bouncerNetwork else { return true }
		guard isCapabilityEnabled(.bouncerNetworks) else {
			failBouncerBinding(reason: String(localized: .Bouncer.networkBindUnavailable))
			return false
		}
		send(.bouncer, arguments: ["BIND", binding.networkIdentifier])
		return true
	}

	/// Ends a connection that is not attached to its network. Trying again by
	/// itself would be refused the same way, so no reconnect is scheduled.
	private func failBouncerBinding(reason: String) {
		guard isDisconnecting == false, isQuitting == false else { return }
		printDebugInformation(toConsole: reason)
		cancelReconnect()
		disconnect()
	}

	// MARK: - Outbound

	func requestBouncerNetworks() {
		guard canManageBouncerNetworks else { return }
		send(.bouncer, arguments: ["LISTNETWORKS"])
	}

	func addBouncerNetwork(_ edit: BouncerNetworkEdit) {
		guard canManageBouncerNetworks else { return }
		soju.lastFailure = nil
		send(.bouncer, arguments: ["ADDNETWORK", edit.attributeText])
	}

	func changeBouncerNetwork(_ identifier: String, with edit: BouncerNetworkEdit) {
		guard canManageBouncerNetworks, BouncerNetworkAttributes.isValidNetworkIdentifier(identifier) else { return }
		soju.lastFailure = nil
		send(.bouncer, arguments: ["CHANGENETWORK", identifier, edit.attributeText])
	}

	func deleteBouncerNetwork(_ identifier: String) {
		guard canManageBouncerNetworks, BouncerNetworkAttributes.isValidNetworkIdentifier(identifier) else { return }
		soju.lastFailure = nil
		send(.bouncer, arguments: ["DELNETWORK", identifier])
	}

	// MARK: - Inbound

	/** A `BOUNCER` line outside a listing batch: a notification, or the
	 acknowledgement of a management command. */
	func receiveBouncer(_ message: Message) {
		guard bouncerDiscoveryIsEnabled, let subcommand = message.params.first?.uppercased() else { return }

		switch subcommand {
		case "NETWORK":
			guard isCapabilityEnabled(.bouncerNetworks), message.params.count >= 3 else { return }
			receiveBouncerNetworkLine(identifier: message.params[1], attributes: message.params[2])
		case "ADDNETWORK", "CHANGENETWORK", "DELNETWORK":
			/* Without notifications the account's listing has to be asked for
			 again to show what the command did. */
			if isCapabilityEnabled(.bouncerNetworksNotify) == false {
				requestBouncerNetworks()
			}
		default:
			break
		}
	}

	private func receiveBouncerNetworkLine(identifier: String, attributes: String) {
		guard BouncerNetworkAttributes.isValidNetworkIdentifier(identifier) else {
			sojuLogger.error("Ignored a BOUNCER NETWORK line with an invalid identifier")
			return
		}

		if attributes == "*" {
			applyBouncerUpdate(.remove(identifier))
		} else if let changed = BouncerNetworkAttributes.parse(attributes) {
			applyBouncerUpdate(.update(identifier, changed))
		} else {
			sojuLogger.error("Ignored a BOUNCER NETWORK line with invalid attributes")
		}
	}

	/// The answer to `LISTNETWORKS`: every network in the batch, as the whole
	/// listing. One whose attributes cannot be read is still a network the
	/// account has, so its identifier is reported on its own.
	func receiveBouncerNetworkBatch(_ batch: MessageBatch) {
		guard bouncerDiscoveryIsEnabled, isCapabilityEnabled(.bouncerNetworks) else { return }

		var listing: [BouncerNetwork] = []
		var unreadable: [String] = []
		for message in batch.queuedMessages where message.remoteCommand == .bouncer {
			guard message.params.count >= 3, message.params[0].uppercased() == "NETWORK",
			      message.params[2] != "*",
			      BouncerNetworkAttributes.isValidNetworkIdentifier(message.params[1])
			else { continue }

			if let network = BouncerNetwork(id: message.params[1], attributeText: message.params[2]) {
				listing.append(network)
			} else {
				sojuLogger.error("A listed bouncer network has invalid attributes")
				unreadable.append(message.params[1])
			}
		}
		applyBouncerUpdate(.snapshot(listing, unreadable: unreadable))
	}

	private func applyBouncerUpdate(_ update: BouncerNetworkSet.Update) {
		let changes = soju.networks.apply(update)
		guard changes.isEmpty == false || changes.completeListing != nil else { return }

		chatSession?.applyBouncerChanges(changes, from: self)
		ServerSessionBouncerNetworksDidChange(subject: self).post()
	}

	/** A `FAIL BOUNCER` line.

	 On the account connection it answers a management command and is remembered
	 for the pane that sent it. A network connection sends no command but
	 `BIND`, so there it means the bouncer did not attach the connection. */
	func receiveBouncerFailure(_ message: Message) {
		guard message.params.count >= 3 else { return }
		let description = message.params.last ?? ""
		guard isBouncerNetwork == false else {
			failBouncerBinding(reason: String(localized: .Bouncer.networkBindRefused(description)))
			return
		}
		soju.lastFailure = SojuCommandFailure(code: message.params[1], description: description)
		ServerSessionBouncerNetworksDidChange(subject: self).post()
	}
}
