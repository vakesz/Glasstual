// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import UniformTypeIdentifiers

/// An inline image a menu item acts on, carried on the item to its action.
struct TranscriptImageReference {
	let image: NSImage
	/// Where the image was fetched from.
	let address: String
}

/** Copying, saving and following an inline image, each raised by a menu item
 whose represented object is a ``TranscriptImageReference``. */
@MainActor
final class TranscriptImageActions: NSObject {
	private let openLink: (URL) -> Void

	init(openLink: @escaping (URL) -> Void) {
		self.openLink = openLink
		super.init()
	}

	private func reference(from sender: Any?) -> TranscriptImageReference? {
		(sender as? NSMenuItem)?.representedObject as? TranscriptImageReference
	}

	/** AppKit invokes a menu item by selector, which is a runtime boundary. */
	@objc func copyImage(_ sender: Any?) {
		guard let reference = reference(from: sender) else { return }
		NSPasteboard.general.clearContents()
		NSPasteboard.general.writeObjects([reference.image])
	}

	@objc func saveImage(_ sender: Any?) {
		guard let reference = reference(from: sender) else { return }
		let data: Data
		do {
			data = try TranscriptImageExport.pngData(from: reference.image)
		} catch {
			NSApp.presentError(error)
			return
		}
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.png]
		let name = URL(string: reference.address)?.deletingPathExtension().lastPathComponent ?? ""
		panel.nameFieldStringValue = name.isEmpty ? "image.png" : "\(name).png"
		let save: @MainActor (NSApplication.ModalResponse) -> Void = { response in
			guard response == .OK, let url = panel.url else { return }
			Task {
				do {
					try await TranscriptImageExport.write(data, to: url)
				} catch {
					NSApp.presentError(error)
				}
			}
		}
		/* A sheet keeps the panel with the window it belongs to: a free-floating
		 panel can be left behind another application's windows. */
		if let window = NSApp.keyWindow ?? NSApp.mainWindow {
			panel.beginSheetModal(for: window, completionHandler: save)
		} else {
			panel.begin(completionHandler: save)
		}
	}

	@objc func openImageLink(_ sender: Any?) {
		guard let reference = reference(from: sender), let url = URL(string: reference.address) else { return }
		openLink(url)
	}
}
