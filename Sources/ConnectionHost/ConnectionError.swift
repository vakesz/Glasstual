// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

/// Why a connection ended.
enum ConnectionError: Error, Sendable {
	/// Errors returned by the connection library. For example: Network.framework.
	case socket(error: NSError)

	/// Errors the transport itself raised.
	case other(message: String)

	/// The connection could not be secured because of a problem with the
	/// server's certificate.
	case badCertificate(failureReason: String)

	/// The connection could not be secured for some other reason, such as a
	/// handshake failure.
	case unableToSecure(failureReason: String)

	/// The server accepted none of the cipher suites offered, and the user has
	/// not agreed to the ones without forward secrecy.
	case legacyCipherSuitesRequired
}

extension ConnectionError {
	/// An error code the TLS stack does not define reads as an unknown reason.
	init(tlsError errorCode: Int) {
		if let certError = SecureTransportSupport.description(forBadCertificateErrorCode: errorCode) {
			self = .badCertificate(failureReason: certError)

			return
		}

		let tlsError = SecureTransportSupport.description(forErrorCode: errorCode)

		self = .unableToSecure(failureReason: tlsError)
	}
}

extension ConnectionError: CustomNSError {
	/** Error domain and codes are shared with the app across the XPC boundary. */
	static let errorDomain = connectionErrorDomain

	var errorCode: Int {
		let errorCode: ConnectionErrorCode = switch self {
		case .socket:
			.socket
		case .other:
			.other
		case .badCertificate:
			.badCertificate
		case .unableToSecure:
			.unableToSecure
		case .legacyCipherSuitesRequired:
			.legacyCipherSuitesRequired
		}

		return Int(errorCode.rawValue)
	}

	/// Only the sentence crosses the XPC boundary: an underlying error can carry
	/// objects secure coding refuses, and the refusal would lose the disconnect.
	var errorUserInfo: [String: Any] {
		errorDescription.map { [NSLocalizedDescriptionKey: $0] } ?? [:]
	}
}

extension ConnectionError: LocalizedError {
	var errorDescription: String? {
		switch self {
		case let .socket(error):
			error.localizedDescription
		case let .other(message),
		     let .badCertificate(message),
		     let .unableToSecure(message):
			message
		case .legacyCipherSuitesRequired:
			String(localized: .ConnectionErrors.legacyCipherSuitesRequired)
		}
	}
}
