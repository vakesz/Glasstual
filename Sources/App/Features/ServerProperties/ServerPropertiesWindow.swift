// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The Server Properties windows: one per connection, resizable, not modal,
 listed in the Window menu under the connection's name and restored on the
 next launch.

 A window is keyed by the identifier of the connection it edits, so opening a
 connection's properties again brings its window forward rather than opening a
 second one. A restored window finds its connection by that identifier and
 closes itself when the connection no longer exists. */
struct ServerPropertiesScene: Scene {
	let windows: ServerPropertiesWindows

	var body: some Scene {
		WindowGroup(
			String(localized: .ServerProperties.serverPropertiesWindowGroupTitle),
			id: ApplicationSceneID.serverProperties,
			for: String.self
		) { windowID in
			ServerPropertiesWindowRoot(windowID: windowID.wrappedValue, windows: windows)
				.isSceneWindow(ApplicationSceneID.serverProperties, value: windowID.wrappedValue)
		}
		.defaultSize(width: 860, height: 620)
		.windowResizability(.contentMinSize)
	}
}

private struct ServerPropertiesWindowRoot: View {
	let windowID: String?
	let windows: ServerPropertiesWindows
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		if let windowID, let editor = windows.editor(forWindow: windowID) {
			ServerPropertiesWindowContent(editor: editor) { dismiss() }
				.onDisappear { windows.didClose(windowID) }
		} else {
			/* A restored window whose connection was deleted, or a new
			 connection's window from a previous launch: nothing to edit. */
			Color.clear
				.frame(width: 1, height: 1)
				.onAppear { dismiss() }
		}
	}
}

private struct ServerPropertiesWindowContent: View {
	@Bindable var editor: ServerPropertiesEditor
	let close: () -> Void
	/// The pane the window was left on, restored with it.
	@SceneStorage("ServerPropertiesPane") private var storedPane = ""

	var body: some View {
		ServerPropertiesView(model: editor.model, approvals: editor.approvals, commands: editor)
			.frame(minWidth: 680, minHeight: 480)
			.navigationTitle(editor.windowTitle)
			.navigationSubtitle(editor.windowSubtitle)
			/* Closing over unsaved edits asks whether to save them, as a
			 document window does; quitting asks the same of every window. */
			.windowCloseReview(editor.closePolicy) { review in
				editor.closeReview = review
			} review: {
				editor.closeRequestedWithUnsavedChanges()
			}
			.sheet(item: presentedSheet) { presentation in
				MainWindowSheetHost(model: editor.sheetModel, presentation: presentation)
			}
			.alert(
				Text(.ServerProperties.thisConnectionsConfigurationHasChangedDo),
				isPresented: Binding(
					get: { editor.asksToReload },
					set: { isPresented in
						if isPresented == false, editor.asksToReload {
							editor.answerReloadQuestion(reload: false)
						}
					}
				)
			) {
				Button(.ServerProperties.keepEditingButton, role: .cancel) {
					editor.answerReloadQuestion(reload: false)
				}
				Button(.ServerProperties.reloadButton, role: .destructive) {
					editor.answerReloadQuestion(reload: true)
				}
			} message: {
				Text(.ServerProperties.youWillLooseUnsavedChangesIf)
			}
			.onAppear {
				let requested = editor.takeRequestedPane()
				if editor.model.templatePicker == nil,
				   let pane = requested ?? ServerPropertiesSelection(storedName: storedPane),
				   pane.isListed(for: editor.model)
				{
					editor.model.selection = pane
				}
			}
			.onChange(of: editor.model.selection) { _, pane in
				storedPane = pane.storedName
			}
			.onChange(of: editor.closeRequested) { _, requested in
				if requested {
					close()
				}
			}
	}

	private var presentedSheet: Binding<MainWindowSheet?> {
		Binding(
			get: { editor.sheetModel.presentedSheet },
			set: { presentation in
				if presentation == nil {
					editor.sheetModel.dismissPresentedSheet()
				}
			}
		)
	}
}

/** The open Server Properties windows, one editor per window.

 The editor outlives a view rebuild and is what the window menu, `/serverconfig`
 and quitting all ask about; the window only draws it. */
@MainActor
final class ServerPropertiesWindows {
	private let windows: KeyedWindowSessions<ServerPropertiesEditor>
	/// Asked for as an editor is made: the approvals are read from the
	/// settings, which this group is made before.
	private let dependencies: @MainActor () -> ServerPropertiesDependencies
	private let save: @MainActor (ServerConfig, ServerSession?) -> Void
	/// The windows in the order they were opened, so a review starts with the
	/// oldest edits. The order stays here rather than in the keyed group,
	/// which answers by key and keeps no sequence: only this façade needs one,
	/// to walk the unsaved editors oldest first. It appends when an editor is
	/// made — by `open` or by a restore — and removes when its window goes.
	private var order: [String] = []

	init(
		scenes: ApplicationScenes,
		dependencies: @escaping @MainActor () -> ServerPropertiesDependencies,
		restore: @escaping @MainActor (String) -> ServerSession?,
		save: @escaping @MainActor (ServerConfig, ServerSession?) -> Void
	) {
		self.dependencies = dependencies
		self.save = save
		windows = KeyedWindowSessions(
			scenes: scenes,
			sceneID: ApplicationSceneID.serverProperties,
			makeRestored: { ServerPropertiesEditor(session: $0, dependencies: dependencies(), onSave: save) },
			restore: restore,
			onClose: { $0.windowDidClose() }
		)
	}

	/** The editor a window shows. A restored window has none yet, and gets one
	 for its connection as long as that connection still exists. */
	func editor(forWindow windowID: String) -> ServerPropertiesEditor? {
		if let editor = windows.visible(key: windowID) {
			return editor
		}
		guard let editor = windows.restore(key: windowID) else {
			return nil
		}
		order.append(windowID)
		return editor
	}

	/** Opens the properties of `session`, or a new connection's when it is nil.
	 A connection's window that is already open comes forward with its edits.
	 `pane` is the one to show, and `nil` leaves the window where it was. */
	func open(for session: ServerSession?, at pane: ServerPropertiesSelection? = nil) {
		if let session, let existing = windows.visible(key: session.uniqueIdentifier) {
			if let pane, pane.isListed(for: existing.model) {
				existing.model.selection = pane
			}
			windows.show(key: existing.windowID)
		} else {
			let created = makeEditor(for: session)
			created.requestedPane = pane
			order.append(created.windowID)
			windows.open(key: created.windowID) { created }
		}
	}

	/// The window has gone, so the editor it was showing goes with it.
	func didClose(_ windowID: String) {
		order.removeAll { $0 == windowID }
		windows.didClose(key: windowID)
	}

	/// Closes the window of a connection that is being removed. Its edits have
	/// nowhere left to be saved.
	func close(forSession sessionIdentifier: String) {
		guard windows.visible(key: sessionIdentifier) != nil else { return }
		didClose(sessionIdentifier)
		windows.dismiss(key: sessionIdentifier)
	}

	/// The windows holding edits nothing has saved, oldest first.
	var editorsWithUnsavedChanges: [ServerPropertiesEditor] {
		order.compactMap { windows.visible(key: $0) }.filter(\.model.hasUnsavedChanges)
	}

	/// Brings a window forward, for the review quitting asks for.
	func bringForward(_ editor: ServerPropertiesEditor) {
		windows.show(key: editor.windowID)
	}

	private func makeEditor(for session: ServerSession?) -> ServerPropertiesEditor {
		ServerPropertiesEditor(session: session, dependencies: dependencies(), onSave: save)
	}
}
