// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import UniformTypeIdentifiers

/// Something to upload, before it has been copied.
nonisolated enum FileUploadSource: Sendable, Equatable {
	case file(URL)
	/// A pasted image, as PNG or TIFF.
	case image(Data)
	/// Pasted text, sent as a text file.
	case text(String)
}

/// The private copy of one file, which is what the reader confirms and what is sent.
nonisolated struct StagedUpload: Sendable, Equatable, Identifiable {
	enum Preview: Sendable, Equatable {
		case none
		/// A small PNG of the image.
		case image(Data)
		/// The start of the text.
		case text(String)
	}

	let id = UUID()
	let url: URL
	/// The name it is uploaded under.
	let name: String
	let contentType: String
	let byteCount: Int64
	let preview: Preview
	/// Whether it may still tell where it was made.
	let locationMayRemain: Bool
}

/** Copies files into a private folder before the reader is asked about them.

 What the reader confirms is then what is sent, whatever becomes of the file
 meanwhile. The copies are readable only by their owner from the moment they
 exist, hold no location where it can be taken out, and are removed when the
 upload is over and at the next launch. */
actor FileUploadStaging {
	static let maximumFileCount = 10
	static let maximumFileSize: Int64 = 1 << 30
	private static let chunkSize = 1 << 20

	private let folder: URL
	private let maximumFileSize: Int64
	private var isPrepared = false

	init(
		folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("File Uploads", isDirectory: true),
		maximumFileSize: Int64 = FileUploadStaging.maximumFileSize
	) {
		self.folder = folder
		self.maximumFileSize = maximumFileSize
	}

	/// Removes the copies an earlier launch left behind. Copies made since then stay.
	func removeLeftovers() {
		guard isPrepared == false else { return }
		// A link in the folder's place goes itself, not what it leads to.
		try? FileManager.default.removeItem(at: folder)
	}

	/// Removes every copy, once the one being made is.
	func removeAll() {
		isPrepared = false
		removeLeftovers()
	}

	/// Copies every source, or none of them.
	func stage(_ sources: [FileUploadSource]) throws -> [StagedUpload] {
		guard sources.count <= Self.maximumFileCount else { throw FileUploadError.tooManyFiles }
		try prepareFolder()
		var staged: [StagedUpload] = []
		do {
			for source in sources {
				try staged.append(stage(source))
			}
		} catch {
			remove(staged)
			throw error
		}
		return staged
	}

	func remove(_ files: [StagedUpload]) {
		for file in files {
			unlink(file.url.path)
		}
	}

	private func prepareFolder() throws {
		guard isPrepared == false else { return }
		removeLeftovers()
		guard mkdir(folder.path, 0o700) == 0 else { throw FileUploadError.preparationFailed }
		isPrepared = true
	}

	// MARK: - One file

	private func stage(_ source: FileUploadSource) throws -> StagedUpload {
		switch source {
		case let .file(url):
			let name = FileUploadRequest.name(of: url.lastPathComponent)
			let type = UTType(filenameExtension: (name as NSString).pathExtension)
			return try finish(copy(of: url), name: name, type: type, contentType: type?.preferredMIMEType)
		case let .image(data):
			guard let png = FileUploadImage.png(from: data) else { throw FileUploadError.preparationFailed }
			return try finish(write(png), name: "image.png", type: .png, contentType: UTType.png.preferredMIMEType)
		case let .text(text):
			return try finish(
				write(Data(text.utf8)), name: "paste.txt", type: .plainText, contentType: "text/plain; charset=utf-8"
			)
		}
	}

	private func finish(_ copy: URL, name: String, type: UTType?, contentType: String?) throws -> StagedUpload {
		var url = copy
		do {
			try Task.checkCancellation()
			var locationMayRemain = type?.conforms(to: .audiovisualContent) == true
			var preview = StagedUpload.Preview.none
			if let image = FileUploadImage(contentsOf: url) {
				if image.holdsLocation {
					if let data = image.withoutLocation() {
						let stripped = try write(data)
						unlink(url.path)
						url = stripped
					} else {
						locationMayRemain = true
					}
				}
				preview = image.thumbnail().map(StagedUpload.Preview.image) ?? .none
			} else if type?.conforms(to: .image) == true {
				locationMayRemain = true
			} else if type?.conforms(to: .text) == true {
				preview = try .text(Self.beginning(of: url))
			}

			var status = stat()
			guard lstat(url.path, &status) == 0 else { throw FileUploadError.preparationFailed }
			return StagedUpload(
				url: url,
				name: name,
				contentType: contentType ?? "application/octet-stream",
				byteCount: status.st_size,
				preview: preview,
				locationMayRemain: locationMayRemain
			)
		} catch {
			unlink(url.path)
			throw error
		}
	}

	/// The first lines of a text, or nothing when it is not UTF-8.
	private static func beginning(of url: URL) throws -> String {
		let handle = try FileHandle(forReadingFrom: url)
		defer { try? handle.close() }
		let start = try handle.read(upToCount: 2048) ?? Data()
		// The last character may have been cut, which takes up to three bytes.
		let text = (0 ... 3).lazy.compactMap { String(bytes: start.dropLast($0), encoding: .utf8) }.first ?? ""
		return String(text.filter { $0.isNewline || $0 == "\t" || $0.unicodeScalars.allSatisfy {
			$0.properties.generalCategory != .control
		} })
	}

	// MARK: - Copying

	/** Copies a regular file.

	 It is checked on the open descriptor, so what is checked is what is read:
	 neither a link nor a pipe in its place is followed or waited for. */
	private func copy(of source: URL) throws -> URL {
		// A file chosen in the open panel lends its access while it is copied.
		let isLent = source.startAccessingSecurityScopedResource()
		defer {
			if isLent {
				source.stopAccessingSecurityScopedResource()
			}
		}
		// An alias is a file of its own that only stands for the one meant.
		if (try? source.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true {
			throw FileUploadError.notAFile
		}
		let descriptor = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
		guard descriptor >= 0 else {
			throw errno == ELOOP ? FileUploadError.notAFile : .unreadableFile
		}
		let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		defer { try? handle.close() }

		var status = stat()
		guard fstat(descriptor, &status) == 0 else { throw FileUploadError.unreadableFile }
		guard status.st_mode & S_IFMT == S_IFREG else { throw FileUploadError.notAFile }
		guard status.st_size <= maximumFileSize else { throw FileUploadError.tooLarge }

		return try create { copy in
			try Self.copy(from: handle, to: copy, limit: maximumFileSize)
		}
	}

	/// Copies until the end, and no further than `limit` however long the
	/// source turns out to be.
	static func copy(from source: FileHandle, to destination: FileHandle, limit: Int64) throws {
		var copied: Int64 = 0
		while true {
			try Task.checkCancellation()
			let isAtEnd = try autoreleasepool {
				let chunk: Data?
				do {
					chunk = try source.read(upToCount: chunkSize)
				} catch {
					throw FileUploadError.unreadableFile
				}
				guard let chunk, chunk.isEmpty == false else { return true }
				copied += Int64(chunk.count)
				guard copied <= limit else { throw FileUploadError.tooLarge }
				do {
					try destination.write(contentsOf: chunk)
				} catch {
					throw FileUploadError.preparationFailed
				}
				return false
			}
			if isAtEnd {
				return
			}
		}
	}

	private func write(_ data: Data) throws -> URL {
		guard data.count <= maximumFileSize else { throw FileUploadError.tooLarge }
		return try create { copy in
			do {
				try copy.write(contentsOf: data)
			} catch {
				throw FileUploadError.preparationFailed
			}
		}
	}

	/// Makes a file nobody else can read, never into one or through a link
	/// that was already there, and removes it again if `fill` fails.
	private func create(_ fill: (FileHandle) throws -> Void) throws -> URL {
		let url = folder.appendingPathComponent(UUID().uuidString, isDirectory: false)
		let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
		guard descriptor >= 0 else { throw FileUploadError.preparationFailed }
		let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		defer { try? handle.close() }
		do {
			try fill(handle)
		} catch {
			unlink(url.path)
			throw error
		}
		return url
	}
}
