// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// What uploads ask of the rest of the application.
struct FileUploadDependencies {
	let conversation: (_ identifier: String) -> Conversation?
	/// Shows the sheet that asks whether to upload.
	let ask: (FileUploads.Upload) -> Void
	/// Takes that sheet down without an answer.
	let closeQuestion: (FileUploads.Upload.ID) -> Void
	/// Puts a link into a conversation's draft, in place of the text that was
	/// uploaded if it is still there. Nothing is ever sent.
	let addLink: (_ link: URL, _ conversation: String, _ replacedText: String?) -> Void
}

/** The files on their way to a server's file host.

 Every upload is copied, confirmed by the reader, sent one file at a time and
 forgotten. What the reader confirmed is compared with what holds now before
 each file goes out, and the sign-in is read only then. Nothing here is stored. */
@MainActor
@Observable
final class FileUploads {
	enum Phase: Equatable {
		case preparing
		/// The sheet is asking.
		case confirming
		/// Confirmed, behind another upload.
		case waiting
		case uploading(Double)
		case failed(FileUploadError)
	}

	/// Files chosen together, for one conversation.
	struct Upload: Identifiable {
		let id = UUID()
		let conversation: String
		let conversationName: String
		fileprivate(set) var phase = Phase.preparing
		fileprivate(set) var files: [StagedUpload] = []
		/// How many of the files are done.
		fileprivate(set) var sentCount = 0
		/// Where they go, as the sheet shows it.
		fileprivate(set) var destination: FileUploadDestination?
		fileprivate let replacedText: String?

		/// The file being sent, or the one sent next.
		var currentFile: StagedUpload? {
			sentCount < files.count ? files[sentCount] : nil
		}
	}

	private(set) var uploads: [Upload] = []

	@ObservationIgnored private let staging: FileUploadStaging
	@ObservationIgnored private let transfer: FileUploadTransfer
	@ObservationIgnored private let dependencies: FileUploadDependencies
	@ObservationIgnored private var tasks: [Upload.ID: Task<Void, Never>] = [:]
	/// The upload whose task is running, which may be one just cancelled.
	@ObservationIgnored private var sending: Upload.ID?

	init(
		staging: FileUploadStaging = FileUploadStaging(),
		transfer: FileUploadTransfer = FileUploadTransfer(),
		dependencies: FileUploadDependencies
	) {
		self.staging = staging
		self.transfer = transfer
		self.dependencies = dependencies
	}

	/// Removes the copies the last launch left behind.
	func removeLeftovers() {
		Task { [staging] in await staging.removeLeftovers() }
	}

	static func isAvailable(in item: ChatItem?) -> Bool {
		FileUploadDestination(item: item) != nil
	}

	// MARK: - What the reader does

	/// Copies `sources` and then asks whether to upload them. `nil` where
	/// nothing can be uploaded.
	@discardableResult
	func start(_ sources: [FileUploadSource], in conversation: Conversation, replacing text: String? = nil) -> Upload.ID? {
		guard sources.isEmpty == false, Self.isAvailable(in: conversation) else { return nil }
		let upload = Upload(
			conversation: conversation.uniqueIdentifier, conversationName: conversation.name, replacedText: text
		)
		uploads.append(upload)
		tasks[upload.id] = Task { await prepare(upload.id, from: sources) }
		return upload.id
	}

	/// The reader agreed to what the sheet showed.
	func confirm(_ id: Upload.ID) {
		guard let upload = self[id], upload.phase == .confirming else { return }
		if let error = changedDestination(of: upload) {
			update(id) { $0.phase = .failed(error) }
			return
		}
		update(id) { $0.phase = .waiting }
		sendNext()
	}

	/// Sends what is left again, after asking again if it would go elsewhere.
	func retry(_ id: Upload.ID) {
		guard let upload = self[id], case let .failed(error) = upload.phase, error.canRetry else { return }
		switch changedDestination(of: upload) {
		case nil:
			update(id) { $0.phase = .waiting }
			sendNext()
		case .destinationChanged:
			ask(id)
		case let error?:
			update(id) { $0.phase = .failed(error) }
		}
	}

	/// Stops an upload, or forgets one that failed.
	func cancel(_ id: Upload.ID) {
		guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
		let upload = uploads.remove(at: index)
		tasks[id]?.cancel()
		discard(upload.files)
		if upload.phase == .confirming {
			dependencies.closeQuestion(id)
		}
	}

	/// Stops everything. The task ends once no copy is left on disk.
	func finishForTermination() -> Task<Void, Never> {
		for upload in uploads {
			cancel(upload.id)
		}
		return Task { [staging] in await staging.removeAll() }
	}

	// MARK: - Preparing

	private func prepare(_ id: Upload.ID, from sources: [FileUploadSource]) async {
		defer { tasks[id] = nil }
		do {
			let files = try await staging.stage(sources)
			guard self[id] != nil else {
				discard(files)
				return
			}
			update(id) { $0.files = files }
			ask(id)
		} catch {
			update(id) { $0.phase = .failed(error as? FileUploadError ?? .preparationFailed) }
		}
	}

	/// Asks about the destination as it is now.
	private func ask(_ id: Upload.ID) {
		guard let upload = self[id] else { return }
		guard let destination = FileUploadDestination(item: dependencies.conversation(upload.conversation)) else {
			update(id) { $0.phase = .failed(.unavailable) }
			return
		}
		update(id) {
			$0.destination = destination
			$0.phase = .confirming
		}
		if let upload = self[id] {
			dependencies.ask(upload)
		}
	}

	/// Why the files may not go where the reader was shown, or nil while they may.
	private func changedDestination(of upload: Upload) -> FileUploadError? {
		guard let now = FileUploadDestination(item: dependencies.conversation(upload.conversation)) else {
			return .unavailable
		}
		return now == upload.destination ? nil : .destinationChanged
	}

	// MARK: - Sending

	private func sendNext() {
		guard sending == nil, let id = uploads.first(where: { $0.phase == .waiting })?.id else { return }
		sending = id
		update(id) { $0.phase = .uploading(0) }
		tasks[id] = Task {
			await send(id)
			tasks[id] = nil
			sending = nil
			sendNext()
		}
	}

	private func send(_ id: Upload.ID) async {
		do {
			while let upload = self[id], let file = upload.currentFile {
				let link = try await send(file, of: upload)
				guard self[id] != nil else { return }
				dependencies.addLink(link, upload.conversation, upload.replacedText)
				update(id) {
					$0.sentCount += 1
					$0.phase = .uploading(0)
				}
				discard([file])
			}
			uploads.removeAll { $0.id == id }
		} catch {
			// One that was cancelled is gone already.
			update(id) { $0.phase = .failed(error as? FileUploadError ?? .unreachable) }
		}
	}

	private func send(_ file: StagedUpload, of upload: Upload) async throws -> URL {
		if let error = changedDestination(of: upload) {
			throw error
		}
		guard let destination = upload.destination,
		      let session = dependencies.conversation(upload.conversation)?.associatedSession
		else { throw FileUploadError.unavailable }

		let events = try await transfer.send(
			FileUploadRequest(address: destination.address, fileName: file.name, contentType: file.contentType),
			file: file.url,
			credential: FileUploadCredential(session: session, address: destination.address),
			route: SessionWebRoute(session: session)
		)
		for try await event in events {
			switch event {
			case let .progress(fraction):
				update(upload.id) { $0.phase = .uploading(fraction) }
			case let .finished(link):
				return link
			}
		}
		throw CancellationError()
	}

	// MARK: - Keeping count

	private subscript(id: Upload.ID) -> Upload? {
		uploads.first { $0.id == id }
	}

	private func update(_ id: Upload.ID, _ change: (inout Upload) -> Void) {
		guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
		change(&uploads[index])
	}

	private func discard(_ files: [StagedUpload]) {
		guard files.isEmpty == false else { return }
		Task { [staging] in await staging.remove(files) }
	}
}

extension FileUploads: ChatSessionPresenting {
	func chatSession(_: ChatSession, didRemoveConversation conversation: Conversation, on _: ServerSession) {
		cancelAll(in: [conversation.uniqueIdentifier])
	}

	func chatSession(_: ChatSession, didRemoveSession session: ServerSession) {
		cancelAll(in: session.conversationList.map(\.uniqueIdentifier))
	}

	private func cancelAll(in conversations: [String]) {
		for upload in uploads where conversations.contains(upload.conversation) {
			cancel(upload.id)
		}
	}
}
