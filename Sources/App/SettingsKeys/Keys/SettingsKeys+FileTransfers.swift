// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

nonisolated extension SettingsKeys {
	/// DCC transfers: how a request is answered and how the listener is reached.
	enum FileTransfers {
		private static let group = "File Transfers -> "

		static let requestReplyAction = SettingsKey(
			group + "Request Reply Action",
			default: FileTransferRequestBehavior.openDialog,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersReplyActionLabel),
			importRisk: .becomes(
				.integer(Int(FileTransferRequestBehavior.automaticallyDownload.rawValue)),
				warning: .SettingsTransfer.riskyAutomaticDownloads
			)
		)

		static let ipAddressDetectionMethod = SettingsKey(
			group + "IP Address Detection Method",
			default: FileTransferIPAddressSource.routerThenIpify,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersDetectionLabel)
		)

		/** The ports the DCC listener may bind.

		 Anything below 1024 is privileged, and a sandboxed process cannot bind
		 one at all, so this is what a valid port is here rather than a
		 suggestion the field makes. */
		static let portRange: ClosedRange<UInt16> = 1024 ... 65535

		/** The ordered-pair rule, written once for both ends of the range.

		 Either end can arrive on its own, so each is checked against whatever
		 the other end holds once the import lands — the value carried in the
		 same file, or the declared default when the file does not carry it. */
		private static func ordered(
			against other: @autoclosure @escaping @Sendable () -> SettingsKey<UInt16>,
			_ isOrdered: @escaping @Sendable (UInt16, UInt16) -> Bool
		) -> @Sendable (UInt16, [String: PropertyListValue]) -> Bool {
			{ value, values in
				let key = other()
				let limit = values[key.name].flatMap { UInt16.settingValue(from: $0.propertyListObject) }
					?? key.defaultValue
				return isOrdered(value, limit)
			}
		}

		static let portRangeStart: SettingsKey<UInt16> = SettingsKey(
			group + "Port Range Start",
			default: UInt16(1115),
			shown: .in(.fileTransfers, as: .Settings.fileTransfersPortRangeFirst),
			validation: { Self.portRange.contains($0) },
			relatedValidation: ordered(against: portRangeEnd, <=)
		)

		static let portRangeEnd: SettingsKey<UInt16> = SettingsKey(
			group + "Port Range End",
			default: UInt16(1130),
			shown: .in(.fileTransfers, as: .Settings.fileTransfersPortRangeLast),
			validation: { Self.portRange.contains($0) },
			relatedValidation: ordered(against: portRangeStart, >=)
		)

		static let requestsAreReversed = SettingsKey(
			group + "Requests Are Reversed",
			default: false,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersReverseDcc)
		)

		static let manuallyEnteredIPAddress = SettingsKey(
			group + "Manually Entered IP Address",
			default: "",
			traits: [.unregistered, .excludedFromExport],
			shown: .in(.fileTransfers, as: .Settings.fileTransfersManualAddressLabel),
			validation: { $0.isEmpty || $0.isIPAddress }
		)

		static let ipAddressInterfaceName = SettingsKey(
			group + "IP Address Interface Name",
			default: "",
			traits: [.unregistered, .excludedFromExport],
			shown: .in(.fileTransfers, as: .Settings.fileTransfersInterfaceLabel)
		)

		/// A security-scoped bookmark, meaningless in another user account.
		static let downloadFolderBookmark = SettingsKey(
			group + "Download Folder Bookmark",
			default: Data(),
			traits: [.unregistered, .excludedFromExport]
		)

		static let preventIdleSystemSleep = SettingsKey(
			group + "Prevent Idle System Sleep",
			default: true,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersPreventSleep)
		)

		/// Whether a peer's `DCC SSEND` or `SCHAT` is listed. Off declines every
		/// secure offer with a line saying so.
		static let acceptsSecureOffers = SettingsKey(
			group + "Accepts Secure Offers",
			default: true,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersAcceptSecureOffers)
		)

		/// Whether `/dcc send`, `/dcc chat` and Send File offer over TLS. Few
		/// clients take secure offers, so plain is the default.
		static let offersAreSecure = SettingsKey(
			group + "Offers Are Secure",
			default: false,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersOffersAreSecure)
		)

		/// Whether a secure peer that presents no certificate is refused rather
		/// than let in encrypted but unverified.
		static let requirePeerCertificate = SettingsKey(
			group + "Require Peer Certificate",
			default: false,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersRequirePeerCertificate),
			importRisk: .becomes(false, warning: .SettingsTransfer.riskyPeerCertificateNotRequired)
		)

		/// Whether a file an XDCC bot sends in answer to the user's own request
		/// counts as coming from a known person for automatic download.
		static let xdccRequestsAreKnownPeers = SettingsKey(
			group + "XDCC Requests Are Known Peers",
			default: false,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersXdccKnownPeers),
			importRisk: .becomes(true, warning: .SettingsTransfer.riskyXdccKnownPeers)
		)

		/** Whether an offer that names an address on a private network or a VPN is
		 dialled. The peer writes that address, so allowing it lets anyone who
		 sends an offer point this Mac at a device on the user's own network. */
		static let allowsPrivateNetworkPeers = SettingsKey(
			group + "Allows Private Network Peers",
			default: false,
			shown: .in(.fileTransfers, as: .Settings.fileTransfersAllowPrivateNetworks),
			importRisk: .becomes(true, warning: .SettingsTransfer.riskyPrivateNetworkPeers)
		)

		/// The limits, in KB per second, that an upload can be held to. The lower
		/// end keeps one write from taking longer than the send timeout allows.
		static let uploadSpeedLimitRange: ClosedRange<UInt> = 16 ... 1_000_000

		/// How fast one file is sent, in KB per second, where zero means "no
		/// limit". Read when a transfer starts.
		static let uploadSpeedLimit = SettingsKey(
			group + "Upload Speed Limit",
			default: UInt(0),
			shown: .in(.fileTransfers, as: .Settings.fileTransfersLimitUploadSpeed),
			validation: { $0 == 0 || Self.uploadSpeedLimitRange.contains($0) }
		)

		static let all: [any AnySettingsKey] = [
			requestReplyAction, ipAddressDetectionMethod, portRangeStart, portRangeEnd,
			requestsAreReversed, manuallyEnteredIPAddress, ipAddressInterfaceName,
			downloadFolderBookmark, preventIdleSystemSleep,
			acceptsSecureOffers, offersAreSecure, requirePeerCertificate,
			xdccRequestsAreKnownPeers, allowsPrivateNetworkPeers, uploadSpeedLimit,
		]
	}
}

/** What happens when someone offers a file.

 Stored as the integer it declares; a stored value with no matching case falls
 back to the key's declared default. */
enum FileTransferRequestBehavior: UInt, Sendable {
	case ignore = 1
	case openDialog
	case automaticallyDownload
}

extension FileTransferRequestBehavior: SettingEnum {}

/// Where the address offered to the other end comes from.
enum FileTransferIPAddressSource: UInt, Sendable {
	/// The raw value is what is stored, so a case is added at the end: inserting
	/// one in the middle changes what every later case already means.
	case routerOnly
	/// The router's address, or what `api.ipify.org` reports.
	case routerThenIpify
	/// The router's address, or what one of several other services reports.
	case routerThenRandomService
	case manual
}

extension FileTransferIPAddressSource: SettingEnum {}
