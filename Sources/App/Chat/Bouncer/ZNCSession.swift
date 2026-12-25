// Copyright (c) 2011 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the session knows about the bouncer on the other end.

 ZNC can forward the real server's certificate, and its modules take commands
 addressed to them. */
struct ZNCSession {
	/// Whether the server this session reached identified itself as a ZNC.
	var isConnected = false
	/// Whether the `znc.in/cert` module is mid-way through sending the real
	/// server's certificate chain.
	var isSendingCertificateInfo = false
	/// The PEM chain being assembled, line by line, while
	/// ``isSendingCertificateInfo`` is true.
	var certificateChainText: String?
}

extension ServerSession {
	/// The real server's certificate chain, once ZNC has sent all of it.
	var zncCertificateChainData: Data? {
		guard znc.isConnected,
		      znc.isSendingCertificateInfo == false,
		      let certificateData = znc.certificateChainText
		else { return nil }
		return certificateData.data(using: .ascii)
	}
}
