// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol
import os

/// What the connection host reported, handled on the main actor in arrival order.
extension Connection {
	/// Drains the host's callbacks on the main actor in the order they arrived.
	func startDeliveringEvents() {
		Task { [weak self, events] in
			for await event in events {
				guard let self else {
					Self.answerUnhandled(event)
					continue
				}
				if case let .didReceive(lines, acknowledge) = event {
					/* A task of its own, so that terminating the connection can
					 cancel a read parked behind the renderer. The loop still waits
					 for it, which keeps what follows in order, and awaiting a task's
					 value does not cancel it. */
					let reading = Task { await receive(lines) }
					receiveTask = reading
					await reading.value
					receiveTask = nil
					/* Answered once the lines are handled, whatever became of
					 the connection meanwhile: the host is waiting on this reply
					 before it reads again. */
					acknowledge()
				} else {
					handle(event)
				}
			}
		}
	}

	/// Answers an event the connection is gone to handle, so the reply it
	/// carries is not left unsent.
	private static func answerUnhandled(_ event: ConnectionEvent) {
		switch event {
		case let .didReceive(_, acknowledge):
			acknowledge()
		case let .requestInsecureCertificateTrust(response):
			response(false)
		default:
			break
		}
	}

	/** Hands one read's lines to the session, in order.

	 The main actor is given back between every few lines so that a long burst —
	 a `/LIST`, a bouncer's playback — does not hold up drawing. Nothing arrives
	 behind the burst meanwhile: the host reads the next one only after the
	 acknowledgement. */
	private func receive(_ lines: [Data]) async {
		var batchingSession: ServerSession?
		defer { batchingSession?.finishInboundMemberPresentationUpdates() }

		for (index, line) in lines.enumerated() {
			guard let session, !terminal, session.socket === self else { return }
			if !session.isLoggedIn, !session.canContinueConnecting {
				session.cancelReconnect()
				close()
				return
			}
			/* A renderer at capacity must be allowed to drain. Finish the native
			 list snapshot before giving the main actor away. The same boundary is
			 used every 64 lines and before the host's acknowledgement. */
			if batchingSession == nil || !session.renderAdmission.hasCapacity {
				batchingSession?.finishInboundMemberPresentationUpdates()
				batchingSession = nil
				await session.renderAdmission.waitForCapacity()
			}
			guard !Task.isCancelled, terminal == false, session.socket === self else { return }
			if !session.isLoggedIn, !session.canContinueConnecting {
				session.cancelReconnect()
				close()
				return
			}
			if batchingSession == nil {
				session.beginInboundMemberPresentationUpdates()
				batchingSession = session
			}
			if let string = session.decodeIRCLine(line) {
				let signposter = PerformanceSignposts.signposter
				let interval = signposter.beginInterval("InboundLine")
				session.connectionDidReceive(string)
				signposter.endInterval("InboundLine", interval)
			}
			if (index + 1).isMultiple(of: Self.linesPerTurn) {
				batchingSession?.finishInboundMemberPresentationUpdates()
				batchingSession = nil
				await Task.yield()
			}
		}
		batchingSession?.finishInboundMemberPresentationUpdates()
		batchingSession = nil
		await session?.renderAdmission.waitForCapacity()
	}

	/// How many lines are handled before the main actor is offered to other work.
	private static let linesPerTurn = 64

	/// Whether a connect or secure event may still advance this connection. A
	/// session that can no longer continue connecting closes it instead.
	private func admitConnectionProgress() -> Bool {
		guard isDisconnecting == false else { return false }
		guard session?.canContinueConnecting == true else {
			session?.cancelReconnect()
			close()
			return false
		}

		return true
	}

	private func handle(_ event: ConnectionEvent) {
		guard terminal == false, session?.socket === self else {
			Self.answerUnhandled(event)
			return
		}
		switch event {
		case let .willConnectToProxy(host, port):
			session?.connectionWillConnect(toProxy: host, port: port)
		case let .didConnect(host):
			guard admitConnectionProgress() else { return }
			noteConnected(to: host)
			session?.connectionDidConnect()
		case let .didSecure(protocolType, cipherSuite, leafCertificate, assurance):
			guard admitConnectionProgress() else { return }
			noteSecured(leafCertificate: leafCertificate, assurance: assurance)
			session?.connectionDidSecure(protocolType: protocolType, cipherSuite: cipherSuite)
		case .didCloseReadStream:
			noteReadStreamClosed()
			session?.connectionDidCloseReadStream()
		case let .didDisconnect(error):
			didDisconnect(with: error, trigger: .hostDisconnect)
		case .didReceive:
			/* Delivered by `receive(_:)`, which the event loop awaits so that
			 the acknowledgement follows the last line. */
			break
		case let .requestInsecureCertificateTrust(response):
			requestCertificateTrust(response)
		case let .willSend(data):
			willWrite(data)
		case .didSendData:
			didWrite()
		case let .negotiatedWebSocketSubprotocol(name):
			let framing = WebSocketFraming(subprotocolName: name)
			webSocketFraming = framing
			session?.connectionDidNegotiateWebSocket(framing)
		case let .serviceFailed(error):
			didDisconnect(with: error, trigger: .serviceFailure)
		case .serviceInterrupted:
			handleServiceInvalidation(trigger: .serviceInterrupted)
		case .serviceInvalidated:
			handleServiceInvalidation(trigger: .serviceInvalidated)
		}
	}

	private func willWrite(_ data: Data) {
		guard let string = session?.decodeIRCLine(data) else { return }
		pendingStartupEvent = if StartupCommandPolicy.identifiesNickServOnWire(string) {
			.identificationWritten
		} else if !recordedFirstJoin, Message(line: string)?.remoteCommand == .join {
			.firstJoin
		} else {
			nil
		}
		session?.connectionWillSend(string)
	}

	private func didWrite() {
		if let event = pendingStartupEvent {
			config.diagnostics?.record(event)
			if event == .identificationWritten {
				session?.noteNickServIdentificationWritten()
			}
			if event == .firstJoin {
				recordedFirstJoin = true
			}
		}
		pendingStartupEvent = nil
	}
}
