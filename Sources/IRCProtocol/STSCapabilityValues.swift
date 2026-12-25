// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The `sts` capability's parsed key/value list.

 Capability negotiation parses the offer; an authenticated connection retains
 its last persistence offer to renew the policy when it closes. */
public struct STSCapabilityValues: Hashable, Sendable, CustomStringConvertible {
	public private(set) var port: UInt16 = 0
	public private(set) var hasDuration = false
	public private(set) var duration: TimeInterval = 0
	public private(set) var preload = false

	private init() {}

	public static func values(fromCapabilityValues values: [String]) -> STSCapabilityValues? {
		var result = STSCapabilityValues()
		var recognizedKey = false

		for value in values {
			let (key, keyValue) = split(value: value)

			switch key.lowercased() {
			case "port":
				if isDecimalNumber(keyValue), let port = UInt16(keyValue), port > 0 {
					result.port = port
				}

				recognizedKey = true
			case "duration":
				if isDecimalNumber(keyValue), let duration = Double(keyValue) {
					result.hasDuration = true
					// The wire integer has no upper bound. Keep an overflowing
					// offer enforceable without persisting a non-finite expiry.
					result.duration = min(duration, .greatestFiniteMagnitude)
				}

				recognizedKey = true
			case "preload":
				result.preload = true
				recognizedKey = true
			default:
				break
			}
		}

		return recognizedKey ? result : nil
	}

	public var description: String {
		"<STSCapabilityValues port=\(port) duration=\(String(format: "%.0f", duration)) preload=\(preload ? 1 : 0)>"
	}

	private static func split(value: String) -> (key: String, value: String) {
		guard let equalsIndex = value.firstIndex(of: "=") else {
			return (value, "")
		}

		return (
			String(value[..<equalsIndex]),
			String(value[value.index(after: equalsIndex)...])
		)
	}

	private static func isDecimalNumber(_ value: String) -> Bool {
		value.isEmpty == false && value.utf8.allSatisfy { (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }
	}
}
