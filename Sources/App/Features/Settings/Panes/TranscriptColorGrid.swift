// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

/// One colour the transcript theme names, with the two wells that set it.
struct TranscriptThemeColorRole: Identifiable {
	let id: String
	let title: LocalizedStringResource
	let keyPath: WritableKeyPath<TranscriptThemePalette, AdaptiveTranscriptColor>

	static let all = [
		Self(id: "background", title: .TranscriptTheme.background, keyPath: \.background),
		Self(id: "chromeBackground", title: .TranscriptTheme.sidebarBackground, keyPath: \.chromeBackground),
		Self(id: "primaryText", title: .TranscriptTheme.primaryText, keyPath: \.primaryText),
		Self(id: "secondaryText", title: .TranscriptTheme.secondaryText, keyPath: \.secondaryText),
		Self(id: "timestampText", title: .TranscriptTheme.timestampText, keyPath: \.timestampText),
		Self(id: "eventText", title: .TranscriptTheme.eventText, keyPath: \.eventText),
		Self(id: "link", title: .TranscriptTheme.links, keyPath: \.link),
		Self(id: "localNickname", title: .TranscriptTheme.yourNickname, keyPath: \.localNickname),
		Self(id: "remoteNickname", title: .TranscriptTheme.otherNicknames, keyPath: \.remoteNickname),
		Self(
			id: "highlightBackground",
			title: .TranscriptTheme.highlightBackground,
			keyPath: \.highlightBackground
		),
		Self(id: "highlightText", title: .TranscriptTheme.highlightText, keyPath: \.highlightText),
		Self(id: "bubbleIncoming", title: .TranscriptTheme.incomingBubble, keyPath: \.bubbleIncoming),
		Self(id: "bubbleOutgoing", title: .TranscriptTheme.outgoingBubble, keyPath: \.bubbleOutgoing),
		Self(id: "unreadMarker", title: .TranscriptTheme.unreadMarker, keyPath: \.unreadMarker),
		Self(id: "failure", title: .TranscriptTheme.failure, keyPath: \.failure),
	]
}

/// The light and dark wells of every colour role, in a grid so that the two
/// columns line up and carry real headings.
struct TranscriptColorGrid: View {
	let model: SettingsModel

	var body: some View {
		Grid(
			alignment: .leading,
			horizontalSpacing: UISpacing.loose,
			verticalSpacing: UISpacing.regular
		) {
			GridRow {
				Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
				columnHeader(.TranscriptTheme.light)
				columnHeader(.TranscriptTheme.dark)
			}
			.accessibilityHidden(true)

			ForEach(TranscriptThemeColorRole.all) { role in
				GridRow {
					Text(role.title)
						.gridColumnAlignment(.leading)
					colorWell(role, dark: false)
					colorWell(role, dark: true)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private func columnHeader(_ title: LocalizedStringResource) -> some View {
		Text(title)
			.font(.caption)
			.foregroundStyle(.secondary)
	}

	private func colorWell(_ role: TranscriptThemeColorRole, dark: Bool) -> some View {
		let appearance = String(localized: dark ? .TranscriptTheme.dark : .TranscriptTheme.light)
		return ColorPicker(appearance, selection: color(role, dark: dark), supportsOpacity: true)
			.labelsHidden()
			.accessibilityLabel(Text(.Settings.styleColorAccessibility(
				String(localized: role.title),
				appearance
			)))
	}

	private func color(_ role: TranscriptThemeColorRole, dark: Bool) -> Binding<Color> {
		Binding(
			get: {
				let pair = model.transcriptTheme.palette[keyPath: role.keyPath]
				return Color(nsColor: pair.resolved(isDark: dark, systemColors: .standard(isDark: dark)))
			},
			set: { value in
				guard let components = TranscriptThemeColor(NSColor(value)) else { return }
				model.updateTheme {
					var pair = Self.ownColors(for: $0.palette[keyPath: role.keyPath])
					if dark {
						pair.dark = components
					} else {
						pair.light = components
					}
					$0.palette[keyPath: role.keyPath] = pair
				}
			}
		)
	}

	/** The role as the colours the wells show, ready for one to be replaced.

	 Choosing a colour stops a role following the system colour, so the other
	 appearance keeps the system colour the reader saw in its well rather than
	 jumping to the stored stand-in. */
	private static func ownColors(for pair: AdaptiveTranscriptColor) -> AdaptiveTranscriptColor {
		guard pair.system != nil,
		      let light = TranscriptThemeColor(pair.resolved(isDark: false, systemColors: .standard(isDark: false))),
		      let dark = TranscriptThemeColor(pair.resolved(isDark: true, systemColors: .standard(isDark: true)))
		else {
			return pair
		}
		return AdaptiveTranscriptColor(light: light, dark: dark)
	}
}
