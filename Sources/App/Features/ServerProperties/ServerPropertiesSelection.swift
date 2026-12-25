// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One pane of the connection sheet.

 Every case is a pane the detail view draws, and it carries its own sidebar
 row. ``sections(for:)`` says which panes a connection lists, and in what
 order. */
enum ServerPropertiesSelection: CaseIterable, Hashable {
	case general
	case identity
	case profile
	case channelList
	case highlights
	case connectCommands
	case disconnectMessages
	case encoding
	case zncBouncer
	case bouncerNetworks
	case clientCertificate
	case networkSocket
	case proxyServer
	case floodControl

	var title: LocalizedStringResource {
		switch self {
		case .general: .ServerProperties.serverPropertiesNavigationMenuGeneral
		case .identity: .ServerProperties.serverPropertiesNavigationMenuIdentity
		case .profile: .ServerProperties.profilePaneTitle
		case .channelList: .ServerProperties.channelList
		case .highlights: .ServerProperties.serverPropertiesNavigationMenuHighlights
		case .connectCommands: .ServerProperties.connectCommands
		case .disconnectMessages: .ServerProperties.serverPropertiesNavigationMenuMessages
		case .encoding: .ServerProperties.serverPropertiesNavigationMenuEncoding
		case .zncBouncer: .ServerProperties.zncBouncer
		case .bouncerNetworks: .ServerProperties.bouncerNetworks
		case .clientCertificate: .ServerProperties.clientCertificate
		case .networkSocket: .ServerProperties.networkSocket
		case .proxyServer: .ServerProperties.proxyServer
		case .floodControl: .ServerProperties.floodControl
		}
	}

	/// The SF Symbol the sidebar row carries.
	var symbol: String {
		switch self {
		case .general: "network"
		case .identity: "person.crop.circle"
		case .profile: "person.text.rectangle"
		case .channelList: "number"
		case .highlights: "highlighter"
		case .connectCommands: "terminal"
		case .disconnectMessages: "text.bubble"
		case .encoding: "character.book.closed"
		case .zncBouncer: "server.rack"
		case .bouncerNetworks: "point.3.connected.trianglepath.dotted"
		case .clientCertificate: "checkmark.shield"
		case .networkSocket: "cable.connector"
		case .proxyServer: "arrow.triangle.branch"
		case .floodControl: "speedometer"
		}
	}
}

extension ServerPropertiesSelection {
	enum GroupKind: Hashable {
		case connection
		case bouncer
		case advanced
	}

	/// A titled group of sidebar rows.
	struct Group: Identifiable {
		let id: GroupKind
		let panes: [ServerPropertiesSelection]

		var title: LocalizedStringResource {
			switch id {
			case .connection: .ServerProperties.navigationSectionConnection
			case .bouncer: .ServerProperties.bouncer
			case .advanced: .ServerProperties.serverPropertiesNavigationMenuAdvanced
			}
		}
	}

	/// The panes the sidebar lists for `model`'s connection. A network of a
	/// bouncer account takes its identity, endpoint and socket settings from the
	/// account, so it lists fewer.
	static func sections(for model: ServerPropertiesModel) -> [Group] {
		let profile: [Self] = model.profile == nil ? [] : [.profile]
		guard model.isBouncerNetwork == false else {
			return [
				Group(id: .connection, panes: [.channelList, .highlights, .connectCommands] + profile),
				Group(id: .bouncer, panes: [.bouncerNetworks]),
			]
		}
		return [
			Group(id: .connection, panes: [.general, .identity] + profile + [
				.channelList, .highlights, .connectCommands, .disconnectMessages, .encoding,
			]),
			Group(id: .bouncer, panes: [.zncBouncer, .bouncerNetworks]),
			Group(id: .advanced, panes: [.clientCertificate, .networkSocket, .proxyServer, .floodControl]),
		]
	}

	/// The pane a window stored by name, as its accessibility identifier and
	/// `String(describing:)` spell it.
	init?(storedName name: String) {
		guard let pane = Self.allCases.first(where: { String(describing: $0) == name }) else { return nil }
		self = pane
	}

	/// The name a window stores the pane under.
	var storedName: String {
		String(describing: self)
	}

	/// Whether the sidebar lists this pane for `model`'s connection.
	func isListed(for model: ServerPropertiesModel) -> Bool {
		Self.sections(for: model).contains { $0.panes.contains(self) }
	}
}
