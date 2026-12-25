// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What a network says about `draft/metadata-2`.

 The server lists its limits in the capability's value, as in
 `draft/metadata-2=before-connect,max-subs=50`. Unknown tokens are silently
 ignored, as the specification requires, and so is a limit that is not a
 positive number. */
public nonisolated struct MetadataCapabilityValues: Sendable, Equatable {
	public static let capabilityName = "draft/metadata-2"

	/// `before-connect`: metadata commands work before registration completes.
	public internal(set) var beforeConnect = false
	/// `max-subs`: how many keys one connection may subscribe to.
	public internal(set) var maximumSubscriptions: Int?
	/// `max-keys`: how many keys a target may hold.
	public internal(set) var maximumKeys: Int?
	/// `max-value-bytes`: the longest value the server accepts, in bytes.
	public var maximumValueBytes: Int?

	init() {}

	/// - Parameter values: The capability value split at its commas.
	public init(capabilityValues values: [String]) {
		for value in values {
			let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
			let number = parts.count == 2 ? Int(parts[1]).flatMap { $0 > 0 ? $0 : nil } : nil

			switch parts[0] {
			case "before-connect": beforeConnect = true
			case "max-subs": maximumSubscriptions = number
			case "max-keys": maximumKeys = number
			case "max-value-bytes": maximumValueBytes = number
			default: continue
			}
		}
	}
}
