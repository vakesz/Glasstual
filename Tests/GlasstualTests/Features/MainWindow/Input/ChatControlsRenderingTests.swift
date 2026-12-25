// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import QuartzCore
import SwiftUI
import Testing

@MainActor
@Suite("Rendered chat controls", .serialized)
struct ChatControlsRenderingTests {
	@Test("Command suggestions and argument help fit narrow and wide input bars", arguments: [280, 500], [false, true])
	func commandDiscovery(width: Int, dark: Bool) throws {
		for text in ["/", "/timer 30 1"] {
			let model = SlashCommandDiscoveryModel()
			model.update(text: text, selection: NSRange(location: text.utf16.count, length: 0), isActive: true)
			try #require(model.isVisible)
			let height = SlashCommandDiscoveryView.height(for: model)
			#expect(height > 60 && height < 320)
			if model.isEditingCommand {
				#expect(height > SlashCommandDiscoveryView.rowHeight * 5)
			}
			let root = SlashCommandDiscoveryView(model: model, insert: { _ in })
				.environment(\.colorScheme, dark ? .dark : .light)
				.frame(width: CGFloat(width))
				.background(Color(nsColor: .windowBackgroundColor))
			render(
				root,
				size: NSSize(width: CGFloat(width), height: height),
				dark: dark,
				check: { host in
					// The input bar reserves this height before SwiftUI lays out.
					// A larger fitting size would overlap the transcript or editor.
					#expect(host.fittingSize.height <= height + 1)
					#expect(host.fittingSize.width <= CGFloat(width) + 1)
				}
			)
		}
	}

	private func render<Content: View>(
		_ root: Content,
		size: NSSize,
		dark: Bool,
		check: (NSHostingView<Content>) -> Void
	) {
		let host = NSHostingView(rootView: root)
		let window = NSWindow(
			contentRect: NSRect(origin: .zero, size: size),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.contentView = host
		window.animationBehavior = .none
		window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
		window.order(.below, relativeTo: 0)
		host.layoutSubtreeIfNeeded()
		window.displayIfNeeded()
		CATransaction.flush()
		#expect(host.bounds.width > 0 && host.bounds.height > 0)
		check(host)
	}
}
