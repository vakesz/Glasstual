// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

/** The one profile popover the member list opens, anchored to the member's row.

 ``MemberList`` decides whose profile is open; this places it. The popover
 points out of the inspector from the row it describes, so following the
 pointer on scroll moves it from row to row rather than leaving it hanging
 under a toolbar button. The popover never takes the selection or the
 keyboard: closing it, by a click elsewhere or Escape, only tells the model. */
final class MemberListProfilePresenter: NSObject, NSPopoverDelegate {
	private let model: MemberList
	/// The list the rows are drawn in, which the popover is positioned against.
	private let anchorView: NSView
	/// Where a member's row is in `anchorView`, or `nil` once it has scrolled
	/// out of sight: a popover pointing at nothing on screen says nothing
	/// about whom it describes.
	private let visibleRect: (User.ID) -> NSRect?
	private(set) var popover: NSPopover?
	private var shownMember: User.ID?

	init(model: MemberList, anchorView: NSView, visibleRect: @escaping (User.ID) -> NSRect?) {
		self.model = model
		self.anchorView = anchorView
		self.visibleRect = visibleRect
	}

	/// Opens, moves or closes the popover so it describes `member`, anchored
	/// to that member's row while the row is on screen.
	func present(_ member: User.ID?) {
		guard let member, let rect = visibleRect(member) else {
			close()
			return
		}
		shownMember = member
		if let popover {
			if popover.positioningRect != rect {
				popover.positioningRect = rect
			}
			return
		}
		guard anchorView.window != nil else { return }
		let popover = NSPopover()
		popover.behavior = .transient
		popover.animates = ReduceMotion.isEnabled == false
		popover.delegate = self
		let content = NSHostingController(rootView: MemberListProfilePopover(model: model))
		content.sizingOptions = .preferredContentSize
		popover.contentViewController = content
		self.popover = popover
		popover.show(relativeTo: rect, of: anchorView, preferredEdge: .minX)
	}

	/// Keeps the popover on its row after the rows moved under it.
	func reposition() {
		present(shownMember)
	}

	func close() {
		shownMember = nil
		guard let popover else { return }
		self.popover = nil
		popover.close()
	}

	func popoverDidClose(_ notification: Notification) {
		guard let closed = notification.object as? NSPopover, closed === popover || popover == nil else { return }
		popover = nil
		shownMember = nil
		model.hideProfile()
	}
}

/// The open profile, following the member's changes and the list's
/// presentation.
struct MemberListProfilePopover: View {
	let model: MemberList

	var body: some View {
		if let member = model.profileMember {
			MemberListUserInfoView(content: MemberListUserInfoContent(
				member: member,
				privileges: MemberListRanks.privilegeDescription(for: model.presentationStyle.displayRank(
					isIRCOperator: member.user.isIRCop,
					channelRank: member.rank
				)),
				profile: MemberRowProfile(
					member.user,
					presentation: model.profilePresentation,
					pixelSize: ServerProfilePresentation.profilePixelSize
				)
			))
		}
	}
}
