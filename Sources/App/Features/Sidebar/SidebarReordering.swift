// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A place a row may be moved to: before the item `before` names, or after the
/// last of its kind under `parent`.
struct SidebarOutlineMove: Equatable {
	let identity: SidebarNodeID
	let parent: String?
	let before: String?
}

/// Which moves the sidebar's hierarchy allows, by dragging or by command.
extension SidebarOutlineTree {
	/// The move that takes a row past the one next to it.
	func adjacentMove(_ identity: SidebarNodeID, upward: Bool) -> SidebarOutlineMove? {
		guard identity.isReorderable, let node = nodes[identity],
		      let index = siblings(of: node).firstIndex(where: { $0.identity == identity }) else { return nil }
		let destination = upward ? index - 1 : index + 2
		return proposedMove(identity: identity, parent: node.parentIdentifier, childIndex: destination)
	}

	/// The move that puts a row at `childIndex` among its siblings, or nothing
	/// where the row would not move or may not go there.
	func proposedMove(identity: SidebarNodeID, parent: String?, childIndex: Int) -> SidebarOutlineMove? {
		guard identity.isReorderable, childIndex >= 0, let node = nodes[identity],
		      node.parentIdentifier == parent else { return nil }
		let siblings = siblings(of: node)
		guard childIndex <= siblings.count, let from = siblings.firstIndex(where: { $0.identity == identity }),
		      let move = SidebarReorderPolicy.move(fromOffsets: IndexSet(integer: from), toOffset: childIndex),
		      siblings.indices.contains(move.to) else { return nil }
		if case let .conversation(source) = node.content,
		   case let .conversation(destination) = siblings[move.to].content,
		   !SidebarReorderPolicy.permitsMove(draggedIsChannel: source.kind == .channel, destinationIsChannel: destination.kind == .channel)
		{
			return nil
		}
		return SidebarOutlineMove(identity: identity, parent: parent,
		                          before: childIndex < siblings.count ? siblings[childIndex].identity.itemIdentifier : nil)
	}

	/// The nodes `node` is ordered among: connections move among connections
	/// and conversations among conversations, under the same parent.
	private func siblings(of node: SidebarOutlineNode) -> [SidebarOutlineNode] {
		let all = node.parentIdentifier.flatMap { nodes[.server($0)]?.children }
			?? roots.filter { $0.identity != .favorites }
		return all.filter { $0.identity.isServer == node.identity.isServer }
	}
}
