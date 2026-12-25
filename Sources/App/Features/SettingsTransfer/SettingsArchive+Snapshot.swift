// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension SettingsArchive {
	/// Everything this Mac has stored that an export carries, as an archive.
	static func snapshot(from stores: SettingsStores, sessions: [ServerConfig]) -> SettingsArchive {
		var values: [String: PropertyListValue] = [:]
		var unset: Set<String> = []
		for key in SettingsKeys.allKeys where !SettingsKeys.isExcludedFromExport(key.name)
			&& key.name != SettingsKeys.Sessions.serverSessions.name
		{
			if let value = stores.propertyListValue(for: key)
				?? key.registeredDefault
			{
				values[key.name] = value
			} else {
				unset.insert(key.name)
			}
		}
		return SettingsArchive(values: values, unset: unset,
		                       sessions: sessions.map(SettingsSessionArchive.withoutPendingSecrets),
		                       source: .localRecovery)
	}
}
