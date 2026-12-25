// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** Asking XDCC bots for packs and recognising their answers.

 Every request goes to the bot as an ordinary private message, through the
 connection's flood control, and is remembered in ``XDCCRequestLedger`` so the
 bot's offer can be labelled as the one the user asked for. What the bot says
 back refreshes the request; when it quits, its requests go with it. */
final class XDCCRequester: ConnectionScoped {
	/// What a `/xdcc` request asks a bot for.
	enum Ask {
		case pack(Int, filename: String?)
		case list
		case info(Int)
	}

	private weak var host: (any XDCCHost)?
	/// The packs this connection asked for and is waiting on. The file-transfer
	/// window lists them, so it hears of every change.
	private var ledger = XDCCRequestLedger() {
		didSet {
			guard let host else { return }
			host.environment.services.fileTransfers.presenter?.xdccRequestsDidChange(on: host.owningSession)
		}
	}

	/// Drops requests once the oldest has waited too long.
	private lazy var expiryTimer = SessionTimer { [weak self] _ in self?.expire() }

	init(host: any XDCCHost) {
		self.host = host
	}

	/// The requests waiting for an answer, oldest first.
	var requests: [XDCCRequest] {
		ledger.requests
	}

	/// `/xdcc`, with what was typed after it.
	func perform(_ input: CommandArguments, command: String, targetConversation: Conversation?) {
		guard let host else { return }
		perform(input, command: command, targetConversation: targetConversation, on: host)
	}

	// MARK: - Asking

	/// Asks `bot` for something, and remembers a pack or list request so its
	/// offer can be matched. `false` when nothing was sent.
	@discardableResult
	func ask(_ bot: String, for ask: Ask) -> Bool {
		guard let host else { return false }
		guard host.isLoggedIn else {
			host.printDebugInformation(toConsole: String(localized: .IRC.failedToSendDataToServer))
			return false
		}
		let text: String
		let kind: XDCCRequest.Kind?
		let label: String
		switch ask {
		case let .pack(pack, filename):
			text = "XDCC SEND #\(pack)"
			kind = .pack(pack)
			label = Self.label(pack: pack, description: filename)
		case .list:
			text = "XDCC LIST"
			kind = .list
			label = String(localized: .IRC.xdccListLabel)
		case let .info(pack):
			text = "XDCC INFO #\(pack)"
			kind = nil
			label = Self.label(pack: pack, description: nil)
		}

		if let kind {
			let now = Date.now
			let description: String? = if case let .pack(_, filename) = ask {
				filename?.safeFilename
			} else {
				nil
			}
			let request = XDCCRequest(
				id: UUID(), bot: bot, botUserHost: XDCCRequestLedger.userHost(of: host.findUser(bot)?.hostmask),
				kind: kind, packDescription: description, size: nil, status: .sent,
				startupIdentifier: host.startupIdentifier, requestedAt: now, refreshedAt: now
			)
			guard ledger.record(request) else {
				host.printDebugInformation(String(localized: .IRC.xdccTooManyRequests))
				return false
			}
			scheduleExpiry()
		}

		host.sendUnprinted(.privmsg, to: bot, text: text)
		host.printDebugInformation(ask.isInfo
			? String(localized: .IRC.xdccAskedForInfo(bot, label))
			: String(localized: .IRC.xdccRequested(label, bot)))
		return true
	}

	/** Withdraws one request, from the File Transfers window: a bot that has
	 started sending is told to cancel, one that has only queued the pack is
	 told to remove it. */
	func cancel(_ id: XDCCRequest.ID) {
		guard let host, let request = ledger.remove(id: id), host.isLoggedIn else { return }
		switch (request.status, request.kind) {
		case (.sending, _):
			host.sendUnprinted(.privmsg, to: request.bot, text: "XDCC CANCEL")
		case let (_, .pack(pack)):
			host.sendUnprinted(.privmsg, to: request.bot, text: "XDCC REMOVE #\(pack)")
		case (_, .list):
			break
		}
		host.printDebugInformation(String(localized: .IRC.xdccRemovedPack(Self.label(for: request), request.bot)))
	}

	/// Tells the bot to stop sending, stops the transfers its requests turned
	/// into, and forgets its requests.
	func cancelAll(from bot: String) {
		guard let host else { return }
		guard host.isLoggedIn else {
			host.printDebugInformation(toConsole: String(localized: .IRC.failedToSendDataToServer))
			return
		}
		host.sendUnprinted(.privmsg, to: bot, text: "XDCC CANCEL")
		_ = ledger.remove(bot: bot, casefold: host.casefoldNickname)
		host.environment.services.fileTransfers.presenter?.stopRequestedTransfers(from: bot, on: host.owningSession)
		host.printDebugInformation(String(localized: .IRC.xdccCancelled(bot)))
	}

	/// Leaves a bot's queue, for one pack or all of them, and forgets the
	/// matching requests.
	func leaveQueue(of bot: String, pack: Int?) {
		guard let host else { return }
		guard host.isLoggedIn else {
			host.printDebugInformation(toConsole: String(localized: .IRC.failedToSendDataToServer))
			return
		}
		host.sendUnprinted(.privmsg, to: bot, text: pack.map { "XDCC REMOVE #\($0)" } ?? "XDCC REMOVE")
		_ = ledger.remove(bot: bot, pack: pack, casefold: host.casefoldNickname)
		host.printDebugInformation(pack.map {
			String(localized: .IRC.xdccRemovedPack(Self.label(pack: $0, description: nil), bot))
		} ?? String(localized: .IRC.xdccRemovedQueue(bot)))
	}

	// MARK: - What the bot does

	/// Takes the request an incoming offer answers out of the ledger.
	func match(nickname: String, hostmask: String?, filename: String, filesize: UInt64) -> XDCCRequest? {
		guard let host, ledger.isEmpty == false else { return nil }
		let offer = XDCCOffer(
			nickname: nickname, hostmask: hostmask, filename: filename, filesize: filesize,
			startupIdentifier: host.startupIdentifier
		)
		let matched = ledger.match(offer, now: .now, casefold: host.casefoldNickname)
		if matched != nil {
			scheduleExpiry()
		}
		return matched
	}

	/** Reads a bot's private notice or message about a request.

	 Replayed history is never read: a bouncer playing back yesterday's
	 "sending you pack" must not revive a request. */
	func noteText(_ text: String, from message: Message) {
		guard let host, ledger.isEmpty == false, message.isReplayed == false,
		      let bot = message.senderNickname,
		      let parsed = XDCCBotMessage.parse((text as NSString).stripIRCEffects),
		      let (request, isWaiting) = ledger.note(
		      	parsed, from: bot, hostmask: message.senderHostmask, now: .now, casefold: host.casefoldNickname
		      )
		else { return }
		let label = Self.label(for: request)
		switch parsed {
		case let .queued(_, _, position?):
			host.printDebugInformation(String(localized: .IRC.xdccQueuedAtPosition(bot, label, String(position))))
		case .queued:
			host.printDebugInformation(String(localized: .IRC.xdccQueued(bot, label)))
		case .invalidPack:
			host.printDebugInformation(String(localized: .IRC.xdccInvalidPack(bot, label)))
		case let .denied(reason):
			host.printDebugInformation(String(localized: .IRC.xdccDenied(bot, label, reason)))
		case .sending, .alreadyRequested:
			break
		}
		if isWaiting == false {
			scheduleExpiry()
		}
	}

	/// Follows a bot's NICK. Replayed history changes nothing.
	func noteNicknameChange(from old: String, to new: String, message: Message) {
		guard let host, ledger.isEmpty == false, message.isReplayed == false, message.isPrintOnlyMessage == false else { return }
		ledger.nicknameChanged(from: old, to: new, casefold: host.casefoldNickname)
	}

	/// Drops the requests to a bot that quit.
	func noteQuit(of nickname: String, message: Message) {
		guard let host, ledger.isEmpty == false, message.isReplayed == false, message.isPrintOnlyMessage == false else { return }
		if ledger.remove(bot: nickname, casefold: host.casefoldNickname).isEmpty == false {
			scheduleExpiry()
		}
	}

	// MARK: - The end of a connection, and of a request

	func connectionDidReset() {
		expiryTimer.stop()
		ledger.removeAll()
	}

	func cancelScheduledWork() {
		expiryTimer.stop()
	}

	/// Drops expired requests, saying so, and waits for the next one to run out.
	func expire() {
		for request in ledger.expire(now: .now) {
			host?.printDebugInformation(toConsole: String(localized: .IRC.xdccExpired(Self.label(for: request), request.bot)))
		}
		scheduleExpiry()
	}

	private func scheduleExpiry() {
		guard let deadline = ledger.nextExpiry else {
			expiryTimer.stop()
			return
		}
		expiryTimer.start(max(deadline.timeIntervalSinceNow, 0) + 1)
	}

	// MARK: - Labels

	static func label(for request: XDCCRequest) -> String {
		switch request.kind {
		case let .pack(pack): label(pack: pack, description: request.packDescription)
		case .list: String(localized: .IRC.xdccListLabel)
		}
	}

	static func label(pack: Int, description: String?) -> String {
		if let description, description.isEmpty == false {
			return String(localized: .IRC.xdccPackLabelWithFilename(String(pack), description))
		}
		return String(localized: .IRC.xdccPackLabel(String(pack)))
	}
}

private extension XDCCRequester.Ask {
	var isInfo: Bool {
		if case .info = self {
			return true
		}
		return false
	}
}
