// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The SASLprep profile (RFC 4013) that SCRAM applies to a password.

 Two keyboards can write one password as different code points, so both ends
 normalise it before deriving the key. This does the mapping and normalisation
 only. It does not look for prohibited, bidirectional or unassigned characters:
 a server that prepares passwords refuses those when the password is set. */
nonisolated enum SASLprep {
	static func prepared(_ password: String) -> String {
		guard password.utf8.allSatisfy({ $0 < 0x80 }) == false else {
			return password
		}

		var mapped = String.UnicodeScalarView()

		for scalar in password.unicodeScalars {
			if isNonASCIISpace(scalar) {
				mapped.append(" ")
			} else if isMappedToNothing(scalar) == false {
				mapped.append(scalar)
			}
		}

		return String(mapped).precomposedStringWithCompatibilityMapping
	}

	/// RFC 3454 table C.1.2.
	private static func isNonASCIISpace(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.value {
		case 0xA0, 0x1680, 0x2000 ... 0x200B, 0x202F, 0x205F, 0x3000: true
		default: false
		}
	}

	/// RFC 3454 table B.1.
	private static func isMappedToNothing(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.value {
		case 0xAD, 0x034F, 0x1806, 0x180B ... 0x180D, 0x200C, 0x200D, 0x2060, 0xFE00 ... 0xFE0F, 0xFEFF: true
		default: false
		}
	}
}
