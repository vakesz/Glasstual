// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerPropertiesModel {
	/** The first field that stops the window being saved, and the pane it is on.

	 Recomputed from what is on screen rather than remembered from the last
	 press of Save, so the message goes as soon as the field it named is
	 acceptable and Save comes back with it. */
	var validationFault: (selection: ServerPropertiesSelection, message: String)? {
		if config.connectionName.trimmed
			.isEmpty || !ServerPropertiesValidation.isSingleLine(config.connectionName)
		{
			(.general, CommonValidationStrings.singleLineRequired)
		} else if let fault = primaryServerFault {
			(.general, Self.message(for: fault))
		} else if !config.nickname.firstToken.isHostmaskNickname {
			(.identity, CommonValidationStrings.invalidNickname)
		} else if let away = config.awayNickname, !away.isEmpty,
		          !away.firstToken.isHostmaskNickname
		{
			(.identity, CommonValidationStrings.invalidNickname)
		} else if let nickname = ServerPropertiesValidation.invalidAlternateNickname(in: alternateNicknames) {
			(.identity, String(localized: .ServerProperties.pleaseEnterAListOfProperly(nickname)))
		} else if let token = secretText(.saslBearerToken).trimmed.nonEmpty,
		          !OAuthBearerClient.isValidToken(token)
		{
			(.identity, String(localized: .ServerProperties.saslBearerTokenInvalid))
		} else if !config.username.firstToken.isHostmaskUsername {
			(.identity, String(localized: .ServerProperties.pleaseEnterAProperlyFormattedUsername))
		} else if !ServerPropertiesValidation.isRealName(config.realName) {
			(.identity, CommonValidationStrings.invalidRealName)
		} else if !ServerPropertiesValidation.isLeavingComment(config.normalLeavingComment) ||
			!ServerPropertiesValidation.isLeavingComment(config.sleepModeLeavingComment)
		{
			(.disconnectMessages, CommonValidationStrings.maximumLength(
				ServerPropertiesValidation.maximumCommentLength
			))
		} else if Self.proxyTypeUsesAddress(config.proxyType),
		          !proxyAddress.firstToken.isValidInternetAddress
		{
			(.proxyServer, String(localized: .ServerProperties.pleaseEnterAProperlyFormattedProxy))
		} else if Self.proxyTypeUsesAddress(config.proxyType), !proxyPort.isValidInternetPort {
			(.proxyServer, CommonValidationStrings.invalidInternetPort)
		} else {
			nil
		}
	}

	/// What stops the primary endpoint's fields from being an endpoint.
	var primaryServerFault: ServerEndpointFault? {
		ServerEndpointValidation.fault(
			address: resolvedPrimaryServerAddress,
			port: serverPort,
			transport: primaryServerTransport,
			webSocketPath: primaryWebSocketPath
		)
	}

	/// Why the window cannot be saved once saving has been tried, or why the
	/// endpoint list did not open.
	var validationMessage: String? {
		if let message = submission.shown(validationFault?.message) {
			return message
		}
		return refusedEndpointList ? primaryServerFault.map(Self.message(for:)) : nil
	}

	@discardableResult
	func validate() -> Bool {
		submission.attempt()

		guard let fault = validationFault else { return true }

		selection = fault.selection
		return false
	}

	static func proxyTypeUsesAddress(_ type: ConnectionProxyKind) -> Bool {
		[.socks5, .HTTP].contains(type)
	}

	private static func message(for fault: ServerEndpointFault) -> String {
		switch fault {
		case .address: CommonValidationStrings.invalidServerAddress
		case .port: CommonValidationStrings.invalidInternetPort
		case .webSocketPath: String(localized: .ServerProperties.invalidWebSocketPath)
		}
	}
}
