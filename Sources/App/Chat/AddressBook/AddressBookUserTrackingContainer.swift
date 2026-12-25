// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

final class AddressBookUserTrackingContainer {
	/** How the server folds nicknames.

	 The tracker holds the spelling each nickname was added under and folds on
	 lookup, so a `005` that changes `CASEMAPPING` changes only this. The session
	 sets it where it rekeys the user list, which is the same moment. */
	var caseMapping = ISupportCaseMapping.rfc1459

	private var availabilityByNickname: [String: Bool] = [:]

	/// Every tracked nickname, as added, against whether that person is known
	/// to be online.
	var trackedUsers: [String: Bool] {
		availabilityByNickname
	}

	func status(ofUser nickname: String) -> AddressBookUserTrackingStatus {
		guard let canonicalNickname = canonicalNickname(matching: nickname) else {
			return .unknown
		}

		return availabilityByNickname[canonicalNickname] == true ? .available : .notAvailable
	}

	func status(of addressBookEntry: AddressBookEntry) -> AddressBookUserTrackingStatus {
		guard let nickname = addressBookEntry.trackingNickname else {
			return .unknown
		}

		return status(ofUser: nickname)
	}

	/// Starts tracking `nickname`. The caller has already checked, under the
	/// session's casemapping, that no spelling of it is tracked.
	func addTrackedUser(canonical nickname: String) {
		availabilityByNickname[nickname] = false
	}

	/// Stops tracking `nickname`, which must be the spelling stored in
	/// `trackedUsers`.
	func removeTrackedUser(canonical nickname: String) {
		availabilityByNickname.removeValue(forKey: nickname)
	}

	func clearTrackedUsers() {
		availabilityByNickname.removeAll()
	}

	/// Records what the server reported about `nickname`. Someone reported as
	/// online is tracked from then on; every other report is about people who
	/// already are, and being away does not change whether they are online.
	func status(ofTrackedNickname nickname: String, changedTo newStatus: AddressBookUserTrackingStatus) {
		let canonicalNickname = canonicalNickname(matching: nickname)

		switch newStatus {
		case .available, .signedOn:
			availabilityByNickname[canonicalNickname ?? nickname] = true
		case .notAvailable, .signedOff:
			if let canonicalNickname {
				availabilityByNickname[canonicalNickname] = false
			}
		case .away, .notAway, .unknown:
			break
		}
	}

	/** The stored spelling of `nickname`, or `nil` when nobody by that name is
	 tracked.

	 Folded the way the server folds nicknames rather than by
	 `caseInsensitiveCompare`, which is Unicode folding: under RFC 1459 casing
	 `nick[home]` and `nick{home}` are one person. */
	private func canonicalNickname(matching nickname: String) -> String? {
		let folded = IRCCaseFolding.fold(nickname, using: caseMapping)

		return availabilityByNickname.keys.first { IRCCaseFolding.fold($0, using: caseMapping) == folded }
	}
}
