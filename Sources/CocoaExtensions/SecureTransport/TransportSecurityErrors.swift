/* *********************************************************************
 *
 *            Copyright (c) 2024 Codeux Software, LLC
 *     Please see ACKNOWLEDGEMENT for additional information.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 *  * Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *  * Neither the name of "Codeux Software, LLC", nor the names of its
 *    contributors may be used to endorse or promote products derived
 *    from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *********************************************************************** */

import ConnectionCore
import Foundation

/* Compiled, with its String Catalog, into the products that show these
 sentences rather than into `ConnectionCore`: a static library has no bundle to
 carry a catalog in. */

nonisolated extension SecureTransportSupport {
	static func description(forErrorCode originalCode: Int) -> String {
		SecureTransportErrorLocalization.description(for: SecureTransportErrorCode(normalizing: originalCode))
	}

	static func description(forBadCertificateErrorCode code: Int) -> String? {
		badCertificateErrors.contains(code) ? description(forErrorCode: code) : nil
	}

	/** Only the codes that mean the server's certificate failed validation:
	 chain invalid, bad, unknown or missing root, expired, not yet valid, and
	 a host-name mismatch. A peer alert about the client's own certificate,
	 or a session the server closed without a close-notify (-9816, the usual
	 shape of a throttled reconnect), is a plain TLS failure and reads as one. */
	private static let badCertificateErrors: Set<Int> = [
		-9807, -9808, -9812, -9813, -9814, -9815, -9843,
	]
}

private nonisolated struct SecureTransportErrorCode: Sendable {
	let value: Int

	init(normalizing originalValue: Int) {
		value = (-9890 ... -9800).contains(originalValue) && !(-9889 ... -9886).contains(originalValue)
			? originalValue
			: -9999
	}

	var localizationKey: String {
		String(value)
	}
}

private nonisolated enum SecureTransportErrorLocalization {
	static func description(for code: SecureTransportErrorCode) -> String {
		let bundle = Bundle(for: SecureTransportLocalizationBundleToken.self)
		/* The reason is keyed by the OSStatus itself, so it is read by key
		 rather than through a generated symbol. */
		let reason = bundle.localizedString(
			forKey: code.localizationKey,
			value: nil,
			table: "SecureTransportErrorCodes"
		)

		/* Formatted without a locale, so the code keeps its digits ungrouped and
		 still matches the OSStatus it names. */
		let description = String(
			format: localizedString(for: .SecureTransportErrorCodes.errorDescription(reason, code.value), in: bundle),
			reason, code.value
		)

		/* "Handshake failure" names the alert, not the cause, and the cause is
		 the one a reader can act on: the server accepted none of the suites
		 offered. Said after the code rather than instead of the reason, so the
		 number the rest of the sentence carries still matches the OSStatus. */
		guard SecureTransportSupport.namesNoSharedCipherSuite(errorCode: code.value) else {
			return description
		}

		return description + " " + localizedString(for: .SecureTransportErrorCodes.noSharedCipherSuite, in: bundle)
	}

	private static func localizedString(for resource: LocalizedStringResource, in bundle: Bundle) -> String {
		bundle.localizedString(forKey: resource.key, value: nil, table: resource.table)
	}
}

private final nonisolated class SecureTransportLocalizationBundleToken {} // nonisolated: immutable
