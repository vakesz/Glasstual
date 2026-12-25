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
			default: FileTransferRequestBehavior.openDialog
		)

		static let ipAddressDetectionMethod = SettingsKey(
			group + "IP Address Detection Method",
			default: FileTransferIPAddressSource.routerThenIpify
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
			group + "Port Range Start", default: UInt16(1115),
			validation: { Self.portRange.contains($0) },
			relatedValidation: ordered(against: portRangeEnd, <=)
		)
		static let portRangeEnd: SettingsKey<UInt16> = SettingsKey(
			group + "Port Range End", default: UInt16(1130),
			validation: { Self.portRange.contains($0) },
			relatedValidation: ordered(against: portRangeStart, >=)
		)
		static let requestsAreReversed = SettingsKey(group + "Requests Are Reversed", default: false)

		static let manuallyEnteredIPAddress = SettingsKey(
			group + "Manually Entered IP Address",
			default: "",
			traits: [.unregistered, .excludedFromExport],
			validation: { $0.isEmpty || $0.isIPAddress }
		)

		static let ipAddressInterfaceName = SettingsKey(
			group + "IP Address Interface Name",
			default: "",
			traits: [.unregistered, .excludedFromExport]
		)

		/// A security-scoped bookmark, meaningless in another user account.
		static let downloadFolderBookmark = SettingsKey(
			group + "Download Folder Bookmark",
			default: Data(),
			traits: [.unregistered, .excludedFromExport]
		)

		static let preventIdleSystemSleep = SettingsKey(
			group + "Prevent Idle System Sleep",
			default: true
		)

		/// Whether a peer's `DCC SSEND` or `SCHAT` is listed. Off declines every
		/// secure offer with a line saying so.
		static let acceptsSecureOffers = SettingsKey(group + "Accepts Secure Offers", default: true)

		/// Whether `/dcc send`, `/dcc chat` and Send File offer over TLS. Few
		/// clients take secure offers, so plain is the default.
		static let offersAreSecure = SettingsKey(group + "Offers Are Secure", default: false)

		/// Whether a secure peer that presents no certificate is refused rather
		/// than let in encrypted but unverified.
		static let requirePeerCertificate = SettingsKey(group + "Require Peer Certificate", default: false)

		/// Whether a file an XDCC bot sends in answer to the user's own request
		/// counts as coming from a known person for automatic download.
		static let xdccRequestsAreKnownPeers = SettingsKey(group + "XDCC Requests Are Known Peers", default: false)

		/** Whether an offer that names an address on a private network or a VPN is
		 dialled. The peer writes that address, so allowing it lets anyone who
		 sends an offer point this Mac at a device on the user's own network. */
		static let allowsPrivateNetworkPeers = SettingsKey(group + "Allows Private Network Peers", default: false)

		/// The limits, in KB per second, that an upload can be held to. The lower
		/// end keeps one write from taking longer than the send timeout allows.
		static let uploadSpeedLimitRange: ClosedRange<UInt> = 16 ... 1_000_000

		/// How fast one file is sent, in KB per second, where zero means "no
		/// limit". Read when a transfer starts.
		static let uploadSpeedLimit = SettingsKey(
			group + "Upload Speed Limit",
			default: UInt(0),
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

nonisolated extension SettingsKeys {
	/// Transcript logging and the scrollback the transcript keeps.
	enum Logging {
		private static let group = "Logging -> "

		static let logToDisk = SettingsKey(group + "Log To Disk", default: false)
		static let logHighlights = SettingsKey(group + "Log Highlights", default: true)
		static let reloadScrollbackOnLaunch = SettingsKey(
			group + "Reload Scrollback On Launch",
			default: true
		)
		static let loadHistoryLazily = SettingsKey(group + "Load History Lazily", default: true)

		/// How many lines a conversation keeps on disk. The bounds are the ones the
		/// field has always enforced, declared here so an import obeys them too.
		static let scrollbackSaveRange: ClosedRange<UInt> = 100 ... 50000

		/// How many lines the transcript draws, where zero means "no limit".
		static let scrollbackVisibleRange: ClosedRange<UInt> = 100 ... 15000

		static let scrollbackSaveLimit = SettingsKey(
			group + "Scrollback Save Limit",
			default: UInt(15000),
			validation: { Self.scrollbackSaveRange.contains($0) }
		)

		static let scrollbackVisibleLimit = SettingsKey(
			group + "Scrollback Visible Limit",
			default: UInt(0),
			validation: { $0 == 0 || Self.scrollbackVisibleRange.contains($0) }
		)

		/// A security-scoped bookmark for the folder the user picked; useless in
		/// another user account, so it never leaves this one.
		static let transcriptFolderBookmark = SettingsKey(
			group + "Transcript Folder Bookmark",
			default: Data(),
			traits: [.unregistered, .excludedFromExport]
		)

		/// The name of the database this installation minted, so the same file is
		/// reopened on the next launch. A database written by any other schema is
		/// never named here, so it is left where it is and never opened.
		static let scrollbackDatabaseFileName = SettingsKey(
			group + "Scrollback Database File Name",
			default: "",
			traits: [.unregistered, .excludedFromExport]
		)

		static let all: [any AnySettingsKey] = [
			logToDisk, logHighlights, reloadScrollbackOnLaunch, loadHistoryLazily,
			scrollbackSaveLimit, scrollbackVisibleLimit, transcriptFolderBookmark,
			scrollbackDatabaseFileName,
		]
	}
}
