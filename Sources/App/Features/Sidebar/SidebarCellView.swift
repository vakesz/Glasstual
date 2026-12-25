// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// A single reusable native cell. Configuration replaces every presentation
/// value, including the values a previous occupant needed and this one does not.
final class SidebarCellView: NSTableCellView {
	static let reuseIdentifier = NSUserInterfaceItemIdentifier("sidebar-cell")
	let titleField = NSTextField(labelWithString: "")
	let subtitleField = NSTextField(labelWithString: "")
	let networkImage = NSImageView()
	private let subtitleStack = NSStackView()
	let leadingImage = NSImageView()
	let securityImage = NSImageView()
	/// The bell of a muted conversation.
	let muteImage = NSImageView()
	/// The unread count: plain trailing text, as a source list draws it.
	let unreadCountField = NSTextField(labelWithString: "")
	/// A count addressed to the reader: a filled capsule, as Mail draws one.
	let countBadge = SidebarCountBadge()
	private var content: SidebarOutlineNode.Content?
	private var metrics = ListRowMetrics(.medium)
	private var leadingWidth: NSLayoutConstraint?
	private var leadingHeight: NSLayoutConstraint?
	var showMenu: (() -> Bool)?
	var move: ((Bool) -> Bool)?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		identifier = Self.reuseIdentifier
		titleField.lineBreakMode = .byTruncatingTail
		titleField.maximumNumberOfLines = 1
		titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		let spacer = NSView()
		spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
		subtitleField.lineBreakMode = .byTruncatingTail
		subtitleField.maximumNumberOfLines = 1
		subtitleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		unreadCountField.alignment = .right
		unreadCountField.setContentHuggingPriority(.required, for: .horizontal)
		unreadCountField.setContentCompressionResistancePriority(.required, for: .horizontal)
		leadingImage.imageScaling = .scaleProportionallyDown
		subtitleStack.addArrangedSubview(networkImage)
		subtitleStack.addArrangedSubview(subtitleField)
		subtitleStack.orientation = .horizontal
		subtitleStack.alignment = .centerY
		subtitleStack.spacing = UISpacing.tight
		let labels = NSStackView(views: [titleField, subtitleStack])
		labels.orientation = .vertical
		labels.alignment = .leading
		labels.spacing = 1
		labels.detachesHiddenViews = true
		let stack = NSStackView(views: [leadingImage, labels, securityImage, muteImage, spacer, unreadCountField, countBadge])
		stack.orientation = .horizontal
		stack.alignment = .centerY
		stack.spacing = UISpacing.regular
		stack.detachesHiddenViews = true
		stack.translatesAutoresizingMaskIntoConstraints = false
		addSubview(stack)
		textField = titleField
		let leadingWidth = leadingImage.widthAnchor.constraint(equalToConstant: metrics.glyphWidth)
		let leadingHeight = leadingImage.heightAnchor.constraint(equalToConstant: metrics.glyphWidth)
		self.leadingWidth = leadingWidth
		self.leadingHeight = leadingHeight
		NSLayoutConstraint.activate([
			stack.leadingAnchor.constraint(equalTo: leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -UISpacing.tight),
			stack.centerYAnchor.constraint(equalTo: centerYAnchor),
			leadingWidth,
			leadingHeight,
		])
		for view in [
			titleField, subtitleField, networkImage, subtitleStack, leadingImage, securityImage, muteImage,
			unreadCountField, countBadge,
		] {
			view.setAccessibilityElement(false)
		}
		/* One element per row, as a cell: the row's name, state and counts are
		 its label; its value is the state the end-to-end harness reads. */
		setAccessibilityElement(true)
		setAccessibilityRole(.cell)
		setAccessibilityChildren([])
		muteImage.setAccessibilityIdentifier(AccessibilityIdentifier.sidebarRowMuted)
		applyMetrics()
	}

	@available(*, unavailable)
	required init?(coder _: NSCoder) {
		fatalError("SidebarCellView is programmatic")
	}

	/// AppKit sets the table's effective row size here, which follows
	/// System Settings › Appearance › Sidebar icon size.
	override var rowSizeStyle: NSTableView.RowSizeStyle {
		didSet {
			let next = ListRowMetrics(ListRowMetrics.Size(rowSizeStyle))
			guard next != metrics else { return }
			metrics = next
			applyMetrics()
		}
	}

	private func applyMetrics() {
		leadingWidth?.constant = metrics.glyphWidth
		leadingHeight?.constant = metrics.glyphWidth
		leadingImage.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: metrics.textPointSize, weight: .regular)
		let secondary = NSImage.SymbolConfiguration(pointSize: metrics.secondaryPointSize, weight: .regular)
		networkImage.symbolConfiguration = secondary
		securityImage.symbolConfiguration = secondary
		muteImage.symbolConfiguration = secondary
		subtitleField.font = .systemFont(ofSize: metrics.secondaryPointSize)
		applyFonts()
	}

	/// A section heading is small and semibold; a connection's name and an
	/// unread conversation's are semibold at the row's size.
	private func applyFonts() {
		switch content {
		case let .server(server) where server.isFavoritesGroup:
			titleField.font = .systemFont(ofSize: metrics.secondaryPointSize, weight: .semibold)
		case .server:
			titleField.font = .systemFont(ofSize: metrics.textPointSize, weight: .semibold)
		case let .conversation(conversation):
			titleField.font = .systemFont(ofSize: metrics.textPointSize, weight: conversation.drawsTitleAsUnread ? .semibold : .regular)
		case nil:
			titleField.font = .systemFont(ofSize: metrics.textPointSize)
		}
		unreadCountField.font = .monospacedDigitSystemFont(ofSize: metrics.textPointSize, weight: .regular)
		countBadge.label.font = .monospacedDigitSystemFont(ofSize: metrics.secondaryPointSize, weight: .semibold)
	}

	func configure(with node: SidebarOutlineNode) {
		guard content != node.content else { return }
		content = node.content
		setAccessibilityLabel(node.accessibilityDescription)
		subtitleField.stringValue = ""
		subtitleStack.isHidden = true
		networkImage.image = nil
		networkImage.isHidden = true
		leadingImage.image = nil
		leadingImage.isHidden = true
		leadingImage.toolTip = nil
		securityImage.image = nil
		securityImage.isHidden = true
		securityImage.toolTip = nil
		show(mute: nil)
		unreadCountField.stringValue = ""
		unreadCountField.isHidden = true
		unreadCountField.toolTip = nil
		countBadge.label.stringValue = ""
		countBadge.isHidden = true
		countBadge.toolTip = nil
		applyFonts()
		if let subtitle = node.content.subtitle {
			subtitleField.stringValue = subtitle
			subtitleStack.isHidden = false
		}
		switch node.content {
		case let .server(server):
			titleField.stringValue = server.title
			if server.isFavoritesGroup {
				// A section heading, as a source list draws one: no glyph.
			} else if let networkIcon = server.networkIcon {
				leadingImage.image = networkIcon
				leadingImage.isHidden = false
			} else {
				leadingImage.image = NSImage(systemSymbolName: server.identityStyle.icon.symbolName, accessibilityDescription: nil)
				leadingImage.isHidden = false
			}
			if server.isSecured {
				securityImage.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
				securityImage.toolTip = String(localized: .MainWindow.connectionSecurity)
				securityImage.isHidden = false
			}
		case let .conversation(conversation):
			titleField.stringValue = conversation.title
			if conversation.networkTitle != nil, let style = conversation.networkIdentityStyle {
				networkImage.image = NSImage(systemSymbolName: style.icon.symbolName, accessibilityDescription: nil)
				networkImage.isHidden = false
			}
			let symbol = conversation.hasJoinError ? "exclamationmark.triangle.fill" : conversation.kind.glyphSymbolName
			leadingImage.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
			leadingImage.isHidden = false
			if conversation.hasJoinError {
				leadingImage.toolTip = String(localized: .MainWindow.sidebarJoinFailed)
			}
			if let security = conversation.directChatSecurity {
				let description = security == .unverified
					? String(localized: .MainWindow.encryptedDirectChatUnverified)
					: String(localized: .MainWindow.encryptedDirectChat)
				securityImage.image = NSImage(systemSymbolName: security.symbolName, accessibilityDescription: description)
				securityImage.toolTip = description
				securityImage.isHidden = false
			}
			show(mute: conversation.muteDescription)
			switch conversation.countPresentation {
			case .none:
				break
			case let .plain(count):
				unreadCountField.stringValue = count.formatted()
				unreadCountField.isHidden = false
				unreadCountField.toolTip = String(localized: .CommandPalette.unreadMessageCount(count))
			case let .badge(count):
				countBadge.label.stringValue = count.formatted()
				countBadge.fill = Self.badgeFill(for: conversation)
				countBadge.isHidden = false
				countBadge.toolTip = conversation.showsUnreadBadge
					? String(localized: .CommandPalette.unreadMessageCount(count))
					: String(localized: .CommandPalette.highlightCount(count))
			}
		}
		titleField.toolTip = titleField.stringValue
		updateColors()
	}

	/// Draws the bell for `description`, or takes it away. While it is there it
	/// is the cell's one accessibility child, which the end-to-end harness reads;
	/// the row's own label already says it.
	private func show(mute description: String?) {
		muteImage.image = description.flatMap {
			NSImage(systemSymbolName: "bell.slash.fill", accessibilityDescription: $0)
		}
		muteImage.toolTip = description
		muteImage.isHidden = description == nil
		muteImage.setAccessibilityElement(description != nil)
		muteImage.setAccessibilityLabel(description)
		setAccessibilityChildren(description == nil ? [] : [muteImage])
	}

	/// Native outline proxies expose the cell's metadata. Keep disclosure and
	/// selection on AppKit's rows, and place secondary actions on this cell.
	func configureAccessibilityActions(with node: SidebarOutlineNode, canMoveUp: Bool, canMoveDown: Bool) {
		if case .favorite = node.identity {
			setAccessibilityIdentifier(AccessibilityIdentifier.sidebarFavorite(node.identity.itemIdentifier))
			setAccessibilityValue(nil)
		} else {
			let (identifier, state) = Self.accessibilityIdentity(of: node.content)
			setAccessibilityIdentifier(identifier)
			setAccessibilityValue(state.rawValue)
		}
		var actions: [NSAccessibilityCustomAction] = []
		if canMoveUp {
			actions.append(NSAccessibilityCustomAction(name: String(localized: .MainWindow.sidebarMoveUp),
			                                           target: self, selector: #selector(moveSidebarUp)))
		}
		if canMoveDown {
			actions.append(NSAccessibilityCustomAction(name: String(localized: .MainWindow.sidebarMoveDown),
			                                           target: self, selector: #selector(moveSidebarDown)))
		}
		setAccessibilityCustomActions(actions)
	}

	/// `sidebar-row-<kind>-<name>`, and whether the server is connected or the
	/// conversation joined.
	private static func accessibilityIdentity(of content: SidebarOutlineNode.Content)
		-> (identifier: String, state: SidebarRowState)
	{
		switch content {
		case let .server(server):
			return (
				AccessibilityIdentifier.sidebarRow("server", server.title),
				server.isActive ? .connected : .disconnected
			)
		case let .conversation(conversation):
			let kind = switch conversation.kind {
			case .channel: "channel"
			case .direct: "direct"
			case .directChat: "direct-chat"
			case .console: "console"
			}
			return (
				AccessibilityIdentifier.sidebarRow(kind, conversation.title),
				conversation.isActive ? .joined : .notJoined
			)
		}
	}

	override func accessibilityPerformShowMenu() -> Bool {
		showMenu?() ?? false
	}

	@objc private func moveSidebarUp() -> Bool {
		move?(true) ?? false
	}

	@objc private func moveSidebarDown() -> Bool {
		move?(false) ?? false
	}

	override var backgroundStyle: NSView.BackgroundStyle {
		didSet { updateColors() }
	}

	/// The glyph alpha of a row that is not connected or not joined: dimmed,
	/// as a first-party sidebar shows an unavailable item.
	static let inactiveGlyphAlpha: CGFloat = 0.5

	private func updateColors() {
		// NSTableCellView forwards backgroundStyle to direct controls. The
		// stack owns these controls, so forward the native style through it.
		for field in [titleField, subtitleField, unreadCountField] {
			field.cell?.backgroundStyle = backgroundStyle
		}
		for image in [leadingImage, securityImage, muteImage, networkImage] {
			image.cell?.backgroundStyle = backgroundStyle
		}
		subtitleField.textColor = backgroundStyle == .emphasized ? .labelColor : .secondaryLabelColor
		networkImage.contentTintColor = .secondaryLabelColor
		securityImage.contentTintColor = .secondaryLabelColor
		muteImage.contentTintColor = .secondaryLabelColor
		leadingImage.contentTintColor = .controlAccentColor
		unreadCountField.textColor = .secondaryLabelColor
		leadingImage.alphaValue = 1
		if backgroundStyle == .emphasized {
			titleField.textColor = .labelColor
			leadingImage.contentTintColor = .labelColor
			securityImage.contentTintColor = .labelColor
			muteImage.contentTintColor = .labelColor
			networkImage.contentTintColor = .labelColor
			unreadCountField.textColor = .labelColor
			return
		}
		switch content {
		case let .server(server) where server.isFavoritesGroup:
			titleField.textColor = .secondaryLabelColor
		case let .server(server):
			titleField.textColor = server.isActive ? .labelColor : .secondaryLabelColor
			leadingImage.contentTintColor = Self.glyphTint(for: server.identityStyle.color)
			leadingImage.alphaValue = server.isActive ? 1 : Self.inactiveGlyphAlpha
		case let .conversation(conversation):
			networkImage.contentTintColor = conversation.networkIdentityStyle?.color.nsColor ?? .secondaryLabelColor
			titleField.textColor = conversation.isActive ? .labelColor : .secondaryLabelColor
			if conversation.hasJoinError {
				leadingImage.contentTintColor = .systemRed
			} else if !conversation.isActive {
				leadingImage.alphaValue = Self.inactiveGlyphAlpha
			}
		case nil:
			titleField.textColor = .labelColor
		}
	}

	/// A connection's glyph takes the colour the reader gave it; the standard
	/// identity takes the accent, as every glyph in a source list does.
	static func glyphTint(for color: ServerIdentityStyle.Color) -> NSColor {
		color == .standard ? .controlAccentColor : color.nsColor
	}

	/// A capsule takes the colour the reader chose for it, or the accent colour.
	static func badgeFill(for conversation: ConversationRow) -> NSColor {
		conversation.unreadBadgeTint ?? .controlAccentColor
	}
}

/// A count drawn in a filled capsule, its digits black or white, whichever
/// reads on the fill in the current appearance.
final class SidebarCountBadge: NSView {
	let label = NSTextField(labelWithString: "")
	var fill: NSColor = .controlAccentColor {
		didSet { needsDisplay = true }
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		label.alignment = .center
		label.translatesAutoresizingMaskIntoConstraints = false
		label.setAccessibilityElement(false)
		addSubview(label)
		setContentHuggingPriority(.required, for: .horizontal)
		setContentCompressionResistancePriority(.required, for: .horizontal)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: UISpacing.tight + 1),
			label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(UISpacing.tight + 1)),
			label.topAnchor.constraint(equalTo: topAnchor, constant: 1),
			label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
			widthAnchor.constraint(greaterThanOrEqualTo: heightAnchor),
		])
	}

	@available(*, unavailable)
	required init?(coder _: NSCoder) {
		fatalError("SidebarCountBadge is programmatic")
	}

	override var wantsUpdateLayer: Bool {
		true
	}

	override func layout() {
		super.layout()
		layer?.cornerRadius = bounds.height / 2
	}

	override func updateLayer() {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			layer?.backgroundColor = fill.cgColor
			label.textColor = fill.legibleForeground
		}
	}
}

extension ListRowMetrics.Size {
	/// A table's effective row size. A table's own `.default` and a custom
	/// height read as medium, the size AppKit gives a table that sets neither.
	init(_ style: NSTableView.RowSizeStyle) {
		switch style {
		case .small: self = .small
		case .large: self = .large
		case .default, .medium, .custom: self = .medium
		@unknown default: self = .medium
		}
	}
}
