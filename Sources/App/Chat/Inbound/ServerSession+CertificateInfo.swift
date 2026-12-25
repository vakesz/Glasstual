// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

enum CertificateInfoPolicy {
	static func acceptsChunk(_ data: String) -> Bool {
		(2 ... 65).contains(data.count)
	}

	/// Ceiling on the accumulated ZNC certificate chain. A full chain is a
	/// few kilobytes; without a limit the bouncer can append forever.
	static let maximumChainLength = 65536
}

extension ServerSession {
	func receiveCertInfo(_ message: Message) {
		guard message.params.count == 2,
		      znc.isSendingCertificateInfo,
		      batchMessage(ofKind: .zncTLSInfo, containing: message) != nil,
		      message.sender.isServer,
		      message.senderNickname == ServerQuirks.ZNC.messageSender,
		      CertificateInfoPolicy.acceptsChunk(message.sequence),
		      let chainData = znc.certificateChainText,
		      (chainData as NSString).length < CertificateInfoPolicy.maximumChainLength
		else { return }
		znc.certificateChainText = chainData + "\(message.sequence)\n"
	}
}
