// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The File Transfers row: what happens when a file is offered, the address
/// and ports the other end is given, and where downloads land.
struct FileTransfersPane: View {
	/// Wide enough for five digits at the body size.
	private static let portFieldWidth = 64.0
	/// Wide enough for the largest upload limit.
	private static let speedFieldWidth = 72.0
	/// What turning the upload limit on starts from, in KB per second.
	private static let initialUploadSpeedLimit: UInt = 1024

	let model: SettingsModel
	@State private var showsKnownCertificates = false
	/// The interfaces that are up, read when the pane appears.
	@State private var interfaceNames: [String] = []

	private var usesManualAddress: Bool {
		model.settings[SettingsKeys.FileTransfers.ipAddressDetectionMethod] == .manual
	}

	var body: some View {
		Section {
			replyActionPicker
			SettingsToggle(
				title: .Settings.fileTransfersReverseDcc,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.requestsAreReversed)
			)
		} header: {
			Text(.Settings.fileTransfersHeadingRequests)
		}

		Section {
			detectionPicker
			manualAddressField
			portRange
			interfacePicker
			SettingsToggle(
				title: .Settings.fileTransfersAllowPrivateNetworks,
				note: .Settings.fileTransfersAllowPrivateNetworksNote,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.allowsPrivateNetworkPeers)
			)
			uploadLimit
		} header: {
			Text(.Settings.fileTransfersHeadingNetwork)
		}

		Section {
			SettingsFolderPicker(
				label: .Settings.fileTransfersDestinationLabel,
				accessibilityLabel: .Settings.downloadDestination,
				folder: model.downloadFolder,
				emptyTitle: .Settings.noLocationSelected,
				clearTitle: .Settings.fileTransfersUseDownloads,
				canClear: model.usesCustomDownloadFolder,
				select: { model.selectDownloadFolder() },
				clear: { model.clearDownloadFolder() }
			)
			SettingsToggle(
				title: .Settings.fileTransfersPreventSleep,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.preventIdleSystemSleep)
			)
		} header: {
			Text(.Settings.fileTransfersHeadingDownloads)
		} footer: {
			Text(.Settings.fileTransfersDestinationNote)
		}

		secureConnections

		Section {
			SettingsToggle(
				title: .Settings.fileTransfersXdccKnownPeers,
				note: .Settings.fileTransfersXdccKnownPeersNote,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.xdccRequestsAreKnownPeers)
			)
		} header: {
			Text(.Settings.fileTransfersHeadingXdcc)
		}
	}

	/// Encrypted (TLS) transfers and chats: whether to take them, whether to
	/// offer them, how strict to be about the other side, and the certificates
	/// that are trusted.
	private var secureConnections: some View {
		Section {
			SettingsToggle(
				title: .Settings.fileTransfersAcceptSecureOffers,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.acceptsSecureOffers)
			)
			SettingsToggle(
				title: .Settings.fileTransfersOffersAreSecure,
				note: .Settings.fileTransfersOffersAreSecureNote,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.offersAreSecure)
			)
			SettingsToggle(
				title: .Settings.fileTransfersRequirePeerCertificate,
				note: .Settings.fileTransfersRequirePeerCertificateNote,
				isOn: model.settings.binding(for: SettingsKeys.FileTransfers.requirePeerCertificate)
			)
			Button(.Settings.fileTransfersKnownCertificatesButton) { showsKnownCertificates = true }
				.frame(maxWidth: .infinity, alignment: .trailing)
				.accessibilityIdentifier(AccessibilityIdentifier.settingsKnownCertificates)
		} header: {
			Text(.Settings.fileTransfersHeadingSecureConnections)
		}
		.sheet(isPresented: $showsKnownCertificates) {
			DCCKnownCertificatesSheet(model: DCCKnownCertificatesModel(services: model.dependencies.chatServices))
		}
	}

	private var replyActionPicker: some View {
		Picker(selection: model.settings.binding(for: SettingsKeys.FileTransfers.requestReplyAction)) {
			Text(.Settings.fileTransfersReplyIgnore)
				.tag(FileTransferRequestBehavior.ignore)
			Text(.Settings.fileTransfersReplyOpenDialog)
				.tag(FileTransferRequestBehavior.openDialog)
			Text(.Settings.fileTransfersReplyDownload)
				.tag(FileTransferRequestBehavior.automaticallyDownload)
		} label: {
			Text(.Settings.fileTransfersReplyActionLabel)
		}
		.accessibilityLabel(Text(.Settings.fileTransfersReplyActionAccessibility))
	}

	private var detectionPicker: some View {
		Picker(
			selection: model.settings.binding(for: SettingsKeys.FileTransfers.ipAddressDetectionMethod)
		) {
			Text(.Settings.fileTransfersDetectionRouterOnly)
				.tag(FileTransferIPAddressSource.routerOnly)
			Text(.Settings.fileTransfersDetectionRouterFirstParty)
				.tag(FileTransferIPAddressSource.routerThenIpify)
			Text(.Settings.fileTransfersDetectionRouterThirdParty)
				.tag(FileTransferIPAddressSource.routerThenRandomService)
			Text(.Settings.fileTransfersDetectionManual)
				.tag(FileTransferIPAddressSource.manual)
		} label: {
			Text(.Settings.fileTransfersDetectionLabel)
		}
		.accessibilityLabel(Text(.Settings.fileTransfersDetectionAccessibility))
	}

	private var manualAddressField: some View {
		LabeledContent {
			SettingsCommittedField(
				title: .Settings.fileTransfersManualAddressAccessibility,
				value: Self.manualAddress(in: model.settings),
				rejectionMessage: .Settings.fileTransfersManualAddressRejected
			)
		} label: {
			Text(.Settings.fileTransfersManualAddressLabel)
		}
		.disabled(usesManualAddress == false)
	}

	/// The address the user enters. One that is no address leaves the stored one
	/// alone, and an empty field clears it.
	static func manualAddress(in settings: ObservableSettings) -> SettingsFieldValue {
		let key = SettingsKeys.FileTransfers.manuallyEnteredIPAddress
		return SettingsFieldValue(
			text: { settings[key] },
			write: { entered in
				let address = entered.trimmingCharacters(in: .whitespacesAndNewlines)
				guard key.accepts(address) else { return false }
				settings[key] = address
				return true
			}
		)
	}

	/// Which interface connections this Mac makes leave by. A stored one that is
	/// gone stays listed, so that it can be seen and changed.
	private var interfacePicker: some View {
		let key = SettingsKeys.FileTransfers.ipAddressInterfaceName
		let stored = model.settings[key]
		return Picker(selection: model.settings.binding(for: key)) {
			Text(.Settings.fileTransfersInterfaceAutomatic)
				.tag("")
			ForEach(interfaceNames, id: \.self) { name in
				Text(verbatim: name)
					.tag(name)
			}
			if stored.isEmpty == false, interfaceNames.contains(stored) == false {
				Text(.Settings.fileTransfersInterfaceUnavailable(stored))
					.tag(stored)
			}
		} label: {
			Text(.Settings.fileTransfersInterfaceLabel)
		}
		.onAppear { interfaceNames = DCCTransport.interfaceNames() }
	}

	@ViewBuilder
	private var uploadLimit: some View {
		let key = SettingsKeys.FileTransfers.uploadSpeedLimit
		let isLimited = model.settings[key] != 0
		SettingsToggle(
			title: .Settings.fileTransfersLimitUploadSpeed,
			note: .Settings.fileTransfersLimitUploadSpeedNote,
			isOn: Binding(
				get: { model.settings[key] != 0 },
				set: { model.settings[key] = $0 ? Self.initialUploadSpeedLimit : 0 }
			)
		)
		if isLimited {
			LabeledContent {
				SettingsCommittedField(
					title: .Settings.fileTransfersLimitUploadSpeedField,
					value: model.settings.numberField(for: key),
					rejectionMessage: .SettingsTransfer.enterAValidWholeNumber
				)
				.monospacedDigit()
				.frame(idealWidth: Self.speedFieldWidth)
				.fixedSize()
			} label: {
				Text(.Settings.fileTransfersLimitUploadSpeedField)
			}
		}
	}

	private var portRange: some View {
		LabeledContent {
			HStack(spacing: UISpacing.tight) {
				SettingsCommittedField(
					title: .Settings.fileTransfersPortRangeFirst,
					value: model.settings.portField(
						for: SettingsKeys.FileTransfers.portRangeStart,
						limitedBy: SettingsKeys.FileTransfers.portRangeEnd
					),
					rejectionMessage: .SettingsTransfer.enterAValidWholeNumber
				)
				.monospacedDigit()
				.frame(idealWidth: Self.portFieldWidth)
				.fixedSize()
				Text(.Settings.fileTransfersPortRangeSeparator)
				SettingsCommittedField(
					title: .Settings.fileTransfersPortRangeLast,
					value: model.settings.portField(
						for: SettingsKeys.FileTransfers.portRangeEnd,
						limitedBy: SettingsKeys.FileTransfers.portRangeStart
					),
					rejectionMessage: .SettingsTransfer.enterAValidWholeNumber
				)
				.monospacedDigit()
				.frame(idealWidth: Self.portFieldWidth)
				.fixedSize()
			}
		} label: {
			Text(.Settings.fileTransfersPortRangeLabel)
		}
		.accessibilityElement(children: .contain)
	}
}
