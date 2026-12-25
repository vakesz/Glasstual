// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The one message the transfer workflow is waiting to have acknowledged,
/// shown by whichever view owns the presentation.
struct SettingsTransferAlert: ViewModifier {
	let message: SettingsTransferMessage?
	let acknowledge: () -> Void

	func body(content: Content) -> some View {
		content.alert(
			message?.title ?? "",
			isPresented: Binding(
				get: { message != nil },
				set: { isPresented in
					if isPresented == false {
						acknowledge()
					}
				}
			),
			presenting: message
		) { _ in
			Button(PromptStrings.Action.confirmation, action: acknowledge)
				.accessibilityIdentifier(AccessibilityIdentifier.settingsTransferResultConfirm)
		} message: { message in
			Text(verbatim: message.body)
		}
	}
}
