// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

/// A window other than the main one that keeps its own chain of sheets, such
/// as a Server Properties window raising its editors.
@MainActor
protocol SheetHost: AnyObject {
	var sheetModel: MainWindowSheetModel { get }
}

/** Owns one state-driven SwiftUI sheet attached to the application's main
 window, or to the window `host` names. A feature subclasses this to keep
 validation and the closure it reports through beside the model it
 coordinates; the base owns no AppKit view. */
@MainActor
class SheetSession: NSObject {
	weak var window: MainWindow?
	/// The window the sheet is raised on when it is not the main window's.
	weak var host: (any SheetHost)?
	private var content: AnyView?

	@available(*, unavailable)
	override init() {
		fatalError("init() is unavailable; use init(window:)")
	}

	init(window: MainWindow?) {
		self.window = window
		super.init()
	}

	func setContent(_ content: some View) {
		self.content = AnyView(content)
	}

	func startSheet() {
		guard let content else { return }
		if let host {
			host.sheetModel.presentSheet(MainWindowSheet(
				owner: self,
				content: content,
				onDismiss: { [weak self] in self?.sheetDidEnd() }
			))
			return
		}
		guard let mainWindow = window ?? AppServices.delegate.mainWindow else { return }
		window = mainWindow
		mainWindow.sheetModel.presentSheet(MainWindowSheet(
			owner: self,
			content: content,
			onDismiss: { [weak self] in self?.sheetDidEnd() }
		))
	}

	func endSheet() {
		(host?.sheetModel ?? window?.sheetModel)?.dismissSheet(ownedBy: self)
	}

	/// The sheet has left the window, however it went.
	func sheetDidEnd() {}

	/// The user accepted the sheet.
	func submit() {
		endSheet()
	}

	/// The sheet is going away without being accepted.
	func cancel() {
		endSheet()
	}
}
