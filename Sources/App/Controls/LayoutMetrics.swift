// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** The window's spacing scale.

 Everything the app spaces by is one of these, so a value that drifted off the
 scale shows up as a name that does not exist rather than as a number nobody
 questions. The steps are four points apart, with two named in-betweens
 (`snug` and `comfortable`) for the places the input bar and the capsule's
 content need them. There used to be one of these per feature -- the main
 window's, the member list's, the sidebar's, the input bar's -- with the same
 four numbers under four sets of names, which is three chances for one of them
 to be edited on its own and the columns beside it to stop lining up. */
enum UISpacing {
	/// 4 pt. Between an icon and the label it belongs to.
	static let tight: CGFloat = 4
	/// 6 pt. The input capsule's own vertical padding and its gap from the
	/// column's foot: tighter than `regular`, looser than `tight`.
	static let snug: CGFloat = 6
	/// 8 pt. Between neighbouring controls in a strip.
	static let regular: CGFloat = 8
	/// 10 pt. The inset of a field's content from its capsule's sides, and a
	/// transcript's default side padding.
	static let comfortable: CGFloat = 10
	/// 12 pt. A strip's own side margin.
	static let wide: CGFloat = 12
	/// 16 pt. The gap the input capsule keeps from the column's sides, and the
	/// margin a popover keeps around its content.
	static let loose: CGFloat = 16
	/// 20 pt. The margin a sheet keeps around its content.
	static let spacious: CGFloat = 20
}

/// The glyph column both side columns are built around. The member list and
/// the sidebar are two lists of the same shape beside the same conversation, so
/// a glyph column that differed between them would read as a mistake.
enum UIListMetrics {
	/// The column a leading or trailing status glyph is centred in, so that the
	/// labels beside them line up whether or not a row has one.
	static let glyphWidth: CGFloat = 16
}

/** Measurements TextKit 2 gives for a font, taken through a throwaway
 layout: the same numbers the views lay their text out with, without an
 `NSLayoutManager` -- whose answers are TextKit 1's, and which nothing here
 may hold, because a text view that is handed one leaves TextKit 2 for good. */
nonisolated enum TextLineMetrics {
	/// The height of one line set in `font`.
	static func lineHeight(for font: NSFont) -> CGFloat {
		let contentStorage = NSTextContentStorage()
		let layoutManager = NSTextLayoutManager()
		contentStorage.addTextLayoutManager(layoutManager)
		layoutManager.textContainer = NSTextContainer(size: NSSize(width: 10000, height: 10000))
		contentStorage.attributedString = NSAttributedString(string: "X", attributes: [.font: font])
		layoutManager.ensureLayout(for: layoutManager.documentRange)
		return layoutManager.usageBoundsForTextContainer.height
	}
}

/** The text and glyph sizes of a list row, from the row size the table is
 drawn at.

 System Settings › Appearance › Sidebar icon size sets the effective row size
 of every table whose style is `.default`. A source list's own cells take 11,
 13 or 15 pt text and glyphs of the same point size at small, medium and large;
 the sidebar draws its custom cells to the same scale, and the member list
 beside it follows the same setting. */
struct ListRowMetrics: Equatable {
	/// The three sizes System Settings offers.
	enum Size: Equatable {
		case small
		case medium
		case large
	}

	/// The point size of a row's title and of the symbols beside it.
	let textPointSize: CGFloat
	/// The point size of a second line, a count or a secondary glyph.
	let secondaryPointSize: CGFloat
	/// The column a leading glyph is centred in, so titles line up whether or
	/// not a row has one.
	let glyphWidth: CGFloat
	/// The diameter of a person's avatar in a one-line row.
	let avatarSize: CGFloat

	init(_ size: Size) {
		switch size {
		case .small:
			textPointSize = 11
			secondaryPointSize = 10
			glyphWidth = 17
			avatarSize = 20
		case .medium:
			textPointSize = 13
			secondaryPointSize = 11
			glyphWidth = 19
			avatarSize = 24
		case .large:
			textPointSize = 15
			secondaryPointSize = 13
			glyphWidth = 21
			avatarSize = 28
		}
	}

	/// A one-line row that holds an avatar: the avatar and the system's 4 pt
	/// margin above and below it.
	var avatarRowHeight: CGFloat {
		avatarSize + 2 * UISpacing.tight
	}

	/// A row that sets a title over a second line: both lines, the point
	/// between them and a margin above and below, never shorter than a
	/// one-line row of the same size.
	func twoLineRowHeight(oneLineRowHeight: CGFloat) -> CGFloat {
		let title = TextLineMetrics.lineHeight(for: .systemFont(ofSize: textPointSize))
		let subtitle = TextLineMetrics.lineHeight(for: .systemFont(ofSize: secondaryPointSize))
		return max(oneLineRowHeight, (title + 1 + subtitle + 2 * UISpacing.snug).rounded(.up))
	}

	/// A section heading's row: one line of caption text and the margins of a
	/// group row.
	static var sectionRowHeight: CGFloat {
		(TextLineMetrics.lineHeight(for: .preferredFont(forTextStyle: .caption1)) + 2 * UISpacing.tight).rounded(.up)
	}
}
