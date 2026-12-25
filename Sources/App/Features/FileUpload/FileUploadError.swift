// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Why files were not uploaded.
nonisolated enum FileUploadError: Error, Equatable, Sendable {
	// Preparing the copies
	case tooManyFiles
	case notAFile
	case tooLarge
	case unreadableFile
	case preparationFailed

	// Where they go
	case unavailable
	case destinationChanged

	// The way there
	case proxyUnavailable
	case unreachable
	case untrustedCertificate
	case timedOut
	case interrupted

	// What the file host answered
	case signInRequired
	case signInRefused
	case forbidden
	case tooLargeForServer(limit: Int64?)
	case typeRefused
	case rejected(status: Int)
	case serverFailed(status: Int)
	case redirected
	case noUsableLink

	/// Whether the same files can be sent again.
	var canRetry: Bool {
		switch self {
		case .tooManyFiles, .notAFile, .tooLarge, .unreadableFile, .preparationFailed: false
		default: true
		}
	}

	/// The reason a request that got no answer gives.
	init(transport error: any Error) {
		guard let code = (error as? URLError)?.code else {
			self = .unreachable
			return
		}
		self = switch code {
		case .timedOut: .timedOut
		case .networkConnectionLost: .interrupted
		case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
		     .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
		     .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
			.untrustedCertificate
		case .fileDoesNotExist, .fileIsDirectory, .noPermissionsToReadFile, .cannotOpenFile: .unreadableFile
		default: .unreachable
		}
	}
}

extension FileUploadError {
	/// The reason as the reader is told it. What the server wrote about it is
	/// never shown.
	var message: String {
		switch self {
		case .tooManyFiles: String(localized: .FileUpload.errorTooManyFiles(FileUploadStaging.maximumFileCount))
		case .notAFile: String(localized: .FileUpload.errorNotAFile)
		case .tooLarge: String(localized: .FileUpload.errorTooLarge(Self.size(FileUploadStaging.maximumFileSize)))
		case .unreadableFile: String(localized: .FileUpload.errorUnreadableFile)
		case .preparationFailed: String(localized: .FileUpload.errorPreparationFailed)
		case .unavailable: String(localized: .FileUpload.errorUnavailable)
		case .destinationChanged: String(localized: .FileUpload.errorDestinationChanged)
		case .proxyUnavailable: String(localized: .FileUpload.errorProxyUnavailable)
		case .unreachable: String(localized: .FileUpload.errorUnreachable)
		case .untrustedCertificate: String(localized: .FileUpload.errorUntrustedCertificate)
		case .timedOut: String(localized: .FileUpload.errorTimedOut)
		case .interrupted: String(localized: .FileUpload.errorInterrupted)
		case .signInRequired: String(localized: .FileUpload.errorSignInRequired)
		case .signInRefused: String(localized: .FileUpload.errorSignInRefused)
		case .forbidden: String(localized: .FileUpload.errorForbidden)
		case let .tooLargeForServer(limit?): String(localized: .FileUpload.errorTooLargeForServer(Self.size(limit)))
		case .tooLargeForServer(nil): String(localized: .FileUpload.errorTooLargeForServerUnknown)
		case .typeRefused: String(localized: .FileUpload.errorTypeRefused)
		case let .rejected(status): String(localized: .FileUpload.errorRejected(status))
		case let .serverFailed(status): String(localized: .FileUpload.errorServerFailed(status))
		case .redirected: String(localized: .FileUpload.errorRedirected)
		case .noUsableLink: String(localized: .FileUpload.errorNoUsableLink)
		}
	}

	private static func size(_ bytes: Int64) -> String {
		bytes.formatted(.byteCount(style: .file))
	}
}
