// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The sheet Settings ▸ File Transfers opens from Known Certificates….

 This user's own certificates come first, because their fingerprints are what
 the other person reads back; the people this user trusts follow in a table
 that can be searched and pruned. */
struct DCCKnownCertificatesSheet: View {
	@State var model: DCCKnownCertificatesModel
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		/* The stack is only what hosts the system search field in the sheet's
		 toolbar; the title, margins and buttons are the ones every sheet has. */
		NavigationStack {
			VStack(spacing: 0) {
				SheetHeading(.Settings.knownCertificatesTitle)

				VStack(alignment: .leading, spacing: UISpacing.comfortable) {
					ownCertificates
					Text(.Settings.knownCertificatesTrusted)
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					trustedTable
				}
				.padding(.horizontal, SheetMetrics.margin)
				.padding(.top, UISpacing.regular)

				SheetActions(
					confirmTitle: Text(.Settings.knownCertificatesDone),
					confirmIdentifier: AccessibilityIdentifier.knownCertificatesDone,
					confirm: { dismiss() },
					cancel: nil,
					leading: { trustedActions }
				)
			}
			.toolbar(removing: .title)
			.searchable(text: $model.searchText)
		}
		.sheetFrame(.wide, minHeight: 520)
		.task { await model.load() }
		.alert(
			Text(verbatim: model.failure ?? ""),
			isPresented: Binding(get: { model.failure != nil }, set: {
				if $0 == false {
					model.failure = nil
				}
			})
		) {
			Button(PromptStrings.Action.confirmation) { model.failure = nil }
		}
	}

	private var ownCertificates: some View {
		GroupBox {
			VStack(alignment: .leading, spacing: UISpacing.comfortable) {
				ForEach(model.own) { certificate in
					LabeledContent {
						ownCertificateActions(certificate)
					} label: {
						Text(verbatim: certificate.network.name)
						if let fingerprint = certificate.fingerprint {
							Text(verbatim: fingerprint.grouped.joined(separator: "\n"))
								.font(.caption.monospaced())
								.textSelection(.enabled)
						} else {
							Text(.Settings.knownCertificatesNotCreated)
						}
					}
				}
				SettingsNote(.Settings.knownCertificatesYourCertificatesNote)
			}
			.padding(UISpacing.tight)
		} label: {
			Text(.Settings.knownCertificatesYourCertificates)
		}
		.confirmationDialog(
			Text(.Settings.knownCertificatesCreateNewConfirmationTitle(model.pendingReplacement?.network.name ?? "")),
			isPresented: Binding(
				get: { model.pendingReplacement != nil },
				set: {
					if $0 == false {
						model.pendingReplacement = nil
					}
				}
			),
			presenting: model.pendingReplacement
		) { certificate in
			Button(.Settings.knownCertificatesCreateNewAction, role: .destructive) {
				Task { await model.replaceCertificate(of: certificate) }
			}
			Button(PromptStrings.Action.cancel, role: .cancel) {}
		} message: { _ in
			Text(.Settings.knownCertificatesCreateNewConfirmationBody)
		}
	}

	private func ownCertificateActions(_ certificate: DCCKnownCertificatesModel.OwnCertificate) -> some View {
		HStack {
			if let fingerprint = certificate.fingerprint {
				Button(.Settings.knownCertificatesCopyFingerprint) { model.copy(fingerprint) }
					.accessibilityIdentifier(AccessibilityIdentifier.knownCertificatesCopy(certificate.id))
				Button(.Settings.knownCertificatesCreateNew) { model.pendingReplacement = certificate }
					.accessibilityIdentifier(AccessibilityIdentifier.knownCertificatesCreate(certificate.id))
			}
		}
	}

	private var trustedTable: some View {
		VStack(alignment: .leading, spacing: 0) {
			Table(model.visibleTrusted, selection: $model.selection) {
				TableColumn(Text(.Settings.knownCertificatesColumnNetwork)) { Text(verbatim: $0.networkName) }
				TableColumn(Text(.Settings.knownCertificatesColumnNickname)) { Text(verbatim: $0.nickname) }
				TableColumn(Text(.Settings.knownCertificatesColumnFingerprint)) { certificate in
					Text(verbatim: certificate.fingerprint.formatted)
						.font(.body.monospaced())
						.lineLimit(1)
						.truncationMode(.middle)
						.help(Text(verbatim: certificate.fingerprint.formatted))
				}
				.width(min: 160, ideal: 220)
				TableColumn(Text(.Settings.knownCertificatesColumnFirstTrusted)) {
					Text($0.firstTrusted, format: .dateTime.year().month().day())
				}
				TableColumn(Text(.Settings.knownCertificatesColumnLastSeen)) {
					Text($0.lastSeen, format: .dateTime.year().month().day())
				}
			}
			.contextMenu(forSelectionType: DCCKnownCertificatesModel.TrustedCertificate.ID.self) { identifiers in
				if let certificate = model.trusted.first(where: { identifiers.contains($0.id) }), identifiers.count == 1 {
					Button(.Settings.knownCertificatesCopyFingerprint) { model.copy(certificate.fingerprint) }
				}
			}
			.onDeleteCommand(perform: model.selection.isEmpty ? nil : { Task { await model.removeSelected() } })
			.overlay {
				if model.trusted.isEmpty {
					ContentUnavailableView {
						Label(.Settings.knownCertificatesEmpty, systemImage: "lock.shield")
					} description: {
						Text(.Settings.knownCertificatesEmptyDescription)
					}
				}
			}
			.accessibilityIdentifier(AccessibilityIdentifier.knownCertificatesTable)
		}
	}

	/// What can be done to the trusted list, on the leading side of the
	/// sheet's buttons as in a list-managing sheet.
	private var trustedActions: some View {
		HStack(spacing: UISpacing.regular) {
			Button(.Settings.knownCertificatesRemove) { Task { await model.removeSelected() } }
				.disabled(model.selection.isEmpty)
				.accessibilityIdentifier(AccessibilityIdentifier.knownCertificatesRemove)
			Button(.Settings.knownCertificatesRemoveAll) { model.confirmsRemoveAll = true }
				.disabled(model.trusted.isEmpty)
				.accessibilityIdentifier(AccessibilityIdentifier.knownCertificatesRemoveAll)
		}
		.confirmationDialog(Text(.Settings.knownCertificatesRemoveAllConfirmationTitle), isPresented: $model.confirmsRemoveAll) {
			Button(.Settings.knownCertificatesRemoveAllAction, role: .destructive) {
				Task { await model.removeAll() }
			}
			Button(PromptStrings.Action.cancel, role: .cancel) {}
		} message: {
			Text(.Settings.knownCertificatesRemoveAllConfirmationBody)
		}
	}
}
