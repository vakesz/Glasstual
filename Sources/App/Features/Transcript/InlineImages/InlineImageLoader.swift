// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Why one inline image was refused.

 Nothing here reaches the reader: a refused preview leaves the link as it was
 and the reason goes to the unified log. ``logDescription`` is therefore a
 diagnostic and stays untranslated — a `LocalizedError` here would put
 English literals where the catalogs are the only source of user-facing text. */
nonisolated enum InlineImageError: Error, Sendable {
	case invalidResponse
	case unsupportedContent
	case bodyTooLarge
	case resourceLimit
	case hostNotAllowed
	case proxyUnavailable
	case noLongerWanted

	var logDescription: String {
		switch self {
		case .noLongerWanted: "the settings it was asked for under changed while it waited"
		case .invalidResponse: "the server returned an invalid response"
		case .unsupportedContent: "the address does not contain a supported image"
		case .bodyTooLarge: "the body exceeds the download limit"
		case .resourceLimit: "the preview exceeds the resource limits"
		case .hostNotAllowed: "the address names a local or private host"
		case .proxyUnavailable: "the session's proxy has no address or is not running"
		}
	}
}

/// Bounds both work in flight and previews handed to a transcript. The receiver
/// must release a line's reservations when it discards that line's attachments.
@MainActor
final class InlineImageLoader {
	private struct Key: Hashable {
		let view: String
		let line: String
		let link: String
	}

	private enum LoadState {
		/// The budget has no place for it yet.
		case waiting
		case running(Task<Void, Never>)
		/// The preview was handed over and is on screen.
		case resident
	}

	private struct Entry {
		/// The budget's identifier, held in every state.
		let reservation: UUID
		var state: LoadState
	}

	private struct Request {
		let key: Key
		let url: URL
		let route: InlineImageRoute
		let isStillWanted: @MainActor () -> Bool
		let completion: @MainActor (Result<TranscriptInlineImage, Error>) -> Void
	}

	private let limits: InlineImageLimits
	private let budget: InlineImageBudget
	private let protocolClasses: [URLProtocol.Type]
	private let hostResolver: InlineImageHostResolver
	private var entries: [Key: Entry] = [:]

	init(
		limits: InlineImageLimits = .init(),
		budget: InlineImageBudget = .shared,
		protocolClasses: [URLProtocol.Type] = [],
		hostResolver: InlineImageHostResolver? = nil
	) {
		self.limits = limits
		self.budget = budget
		self.protocolClasses = protocolClasses
		// A stubbed protocol never reaches the network, so there is nothing to resolve.
		self.hostResolver = hostResolver ?? (protocolClasses.isEmpty ? .system : .literalOnly)
	}

	isolated deinit {
		for entry in entries.values {
			end(entry)
		}
	}

	/** Fetches the image at `url`, over the proxy of the session it is for.

	 A request the budget has no place for waits its turn. A view that already
	 holds as many previews as it may keeps its later ones waiting until older
	 lines are trimmed. That can take long enough for the reader to change the
	 proxy or turn previews off, so `isStillWanted` is asked when a request that
	 waited is about to start, and one that is not is refused.

	 Answers with `nil` when the request is refused at once, and reports that
	 refusal to `completion`. Cancellation deliberately does not call it. */
	@discardableResult
	func load(
		url: URL,
		route: InlineImageRoute,
		viewIdentifier: String,
		lineNumber: String,
		linkIdentifier: String,
		isStillWanted: @escaping @MainActor () -> Bool = { true },
		completion: @escaping @MainActor (Result<TranscriptInlineImage, Error>) -> Void
	) -> UUID? {
		let key = Key(view: viewIdentifier, line: lineNumber, link: linkIdentifier)
		guard route != .unavailable else {
			completion(.failure(InlineImageError.proxyUnavailable))
			return nil
		}
		guard InlineImageHostPolicy.allowsScheme(of: url) else {
			completion(.failure(InlineImageError.unsupportedContent))
			return nil
		}
		// The spelling alone settles literal addresses and local names without a lookup.
		guard InlineImageHostPolicy.verdict(forHost: url.host(percentEncoded: false)) != .refused else {
			completion(.failure(InlineImageError.hostNotAllowed))
			return nil
		}
		let request = Request(key: key, url: url, route: route, isStillWanted: isStillWanted, completion: completion)
		guard entries[key] == nil,
		      let reservation = budget.request(
		      	view: viewIdentifier,
		      	bytes: limits.workingByteCount,
		      	start: { [weak self, weak budget] reservation in
		      		guard let self else {
		      			budget?.release(reservation)
		      			return
		      		}
		      		start(request, reservation: reservation)
		      	}
		      )
		else {
			completion(.failure(InlineImageError.resourceLimit))
			return nil
		}
		// A request with a place has started by now, and has its entry.
		if entries[key] == nil {
			entries[key] = Entry(reservation: reservation, state: .waiting)
		}
		return reservation
	}

	private func start(_ request: Request, reservation: UUID) {
		let key = request.key
		// Only a request that waited has an entry before it starts.
		if entries[key] != nil, request.isStillWanted() == false {
			entries.removeValue(forKey: key)
			budget.release(reservation)
			request.completion(.failure(InlineImageError.noLongerWanted))
			return
		}
		let limits = limits
		let protocolClasses = protocolClasses
		let hostResolver = hostResolver
		let budget = budget
		let task = Task { [weak self] in
			var retained = false
			defer {
				if !retained {
					if self?.entries[key]?.reservation == reservation {
						self?.entries.removeValue(forKey: key)
					}
					budget.release(reservation)
				}
			}
			do {
				let data = try await InlineImageTransfer.download(
					request.url,
					limits: limits,
					route: request.route,
					protocolClasses: protocolClasses,
					resolver: hostResolver
				)
				let preview = try await InlineImageDecoder.prepare(data, limits: limits)
				try Task.checkCancellation()
				guard self?.entries[key]?.reservation == reservation else { return }
				// Resident before anything that may synchronously clear it: the
				// receiver, or a request that starts in the place this frees.
				self?.entries[key]?.state = .resident
				retained = true
				budget.retain(reservation, bytes: preview.residentByteCount)
				request.completion(.success(TranscriptInlineImage(
					lineNumber: key.line,
					linkIdentifier: key.link,
					sourceURL: request.url,
					imageData: preview.data
				)))
			} catch is CancellationError {
				return
			} catch {
				guard !Task.isCancelled, self?.entries[key]?.reservation == reservation else { return }
				self?.entries.removeValue(forKey: key)
				budget.release(reservation)
				request.completion(.failure(error))
			}
		}
		entries[key] = Entry(reservation: reservation, state: .running(task))
	}

	/// Also releases completed previews. Call only when their attachments are gone.
	func cancelLoads(forView viewIdentifier: String) {
		for key in entries.keys.filter({ $0.view == viewIdentifier }) {
			remove(key)
		}
	}

	/// Call before replacing/removing a line, including edits that reuse its ID.
	func cancelLoads(forView viewIdentifier: String, lineNumber: String) {
		for key in entries.keys.filter({ $0.view == viewIdentifier && $0.line == lineNumber }) {
			remove(key)
		}
	}

	/// Releases a refused completion without touching a replacement's reservation.
	func cancelLoad(_ requestIdentifier: UUID) {
		guard let key = entries.first(where: { $0.value.reservation == requestIdentifier })?.key else { return }
		remove(key)
	}

	private func remove(_ key: Key) {
		guard let entry = entries.removeValue(forKey: key) else { return }
		end(entry)
	}

	private func end(_ entry: Entry) {
		switch entry.state {
		case .waiting, .resident:
			budget.release(entry.reservation)
		case let .running(task):
			// The worker, not cancellation, releases memory still used by ImageIO.
			task.cancel()
		}
	}
}
