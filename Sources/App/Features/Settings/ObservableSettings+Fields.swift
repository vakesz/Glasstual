// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The text fields that store an entry when editing ends.

 Each one holds an entry to what the key's declaration accepts, which is what
 an imported file is held to, and leaves the saved value alone when it refuses. */
extension ObservableSettings {
	/// A field for text that is sent to a server or to other people.
	func textField(for key: SettingsKey<String>) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { self[key] },
			write: { newValue in
				/* A pasted line break would end the command the text is sent in.
				 Emoji joiners are formatting characters rather than control
				 characters, so they pass. */
				guard key.accepts(newValue),
				      newValue.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) == false
				else {
					return false
				}
				self[key] = newValue
				return true
			},
			rejection: { _ in .Settings.textTooLongOrInvalid }
		)
	}

	/// A field for a whole number.
	func numberField(for key: SettingsKey<UInt>) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { String(self[key]) },
			write: { newValue in
				guard let value = UInt(newValue.trimmingCharacters(in: .whitespaces)), key.accepts(value) else {
					return false
				}
				self[key] = value
				return true
			},
			rejection: { Self.numberRejection(of: $0) }
		)
	}

	/** One end of a port range.

	 A port that is valid but would cross the other end takes that end with it,
	 so the range keeps its length and either field can be typed into first. */
	func portField(
		for key: SettingsKey<UInt16>,
		limitedBy other: SettingsKey<UInt16>
	) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { String(self[key]) },
			write: { newValue in
				guard let value = UInt16(newValue.trimmingCharacters(in: .whitespaces)),
				      key.accepts(value, alongside: [other.name: .integer(Int(value))])
				else {
					return false
				}
				if key.accepts(value, alongside: [other.name: .integer(Int(self[other]))]) == false {
					let ports = SettingsKeys.FileTransfers.portRange
					let moved = Int(self[other]) + Int(value) - Int(self[key])
					let partner = UInt16(min(max(moved, Int(ports.lowerBound)), Int(ports.upperBound)))
					let isOrdered = key.accepts(value, alongside: [other.name: .integer(Int(partner))])
					// The other end goes first, so the stored pair is never inverted.
					self[other] = isOrdered ? partner : value
				}
				self[key] = value
				return true
			},
			rejection: { Self.numberRejection(of: $0) }
		)
	}

	/// A field for URL schemes, separated by commas. One bad scheme refuses the
	/// whole entry, so nothing the reader typed goes missing without a word.
	func schemeField(for key: SettingsKey<[String]>) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { self[key].joined(separator: ", ") },
			write: { newValue in
				let schemes = Self.schemes(in: newValue)
				guard key.accepts(schemes) else { return false }
				self[key] = schemes
				return true
			},
			rejection: { _ in .Settings.linkTypesRejected }
		)
	}

	/// A committed identity field. The rule decides what an entry is worth: an
	/// empty one restores the key's default, and one a connection would refuse
	/// is rejected rather than stored.
	func identityField(for key: SettingsKey<String>, rule: IdentityFieldRule) -> SettingsFieldValue {
		SettingsFieldValue(
			text: { self[key] },
			write: { newValue in
				switch rule.outcome(for: newValue) {
				case .reset:
					self.reset(key)
					return true
				case let .store(value):
					guard key.accepts(value) else { return false }
					self[key] = value
					return true
				case .reject:
					return false
				}
			}
		)
	}

	/// Tells an entry that is no number apart from a number the key refuses.
	private static func numberRejection(of text: String) -> LocalizedStringResource {
		let digits = text.trimmingCharacters(in: .whitespaces).drop { $0 == "-" || $0 == "+" }
		let isWholeNumber = digits.isEmpty == false && digits.allSatisfy(\.isWholeNumber)
		return isWholeNumber ? .SettingsTransfer.valueOutsideAllowedRange : .SettingsTransfer.enterAValidWholeNumber
	}

	/// The schemes in a comma-separated list, each once, without the `:` or
	/// `://` a scheme is often written with.
	private static func schemes(in list: String) -> [String] {
		var schemes: [String] = []
		for part in list.split(separator: ",") {
			var scheme = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			for ending in ["://", ":"] where scheme.hasSuffix(ending) {
				scheme.removeLast(ending.count)
			}
			if scheme.isEmpty == false, schemes.contains(scheme) == false {
				schemes.append(scheme)
			}
		}
		return schemes
	}
}
