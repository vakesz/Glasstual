/* *********************************************************************
 *
 *         Copyright (c) 2015 - 2018 Codeux Software, LLC
 *     Please see ACKNOWLEDGEMENT for additional information.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 *  * Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *  * Neither the name of "Codeux Software, LLC", nor the names of its
 *    contributors may be used to endorse or promote products derived
 *    from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *********************************************************************** */

/** An edit to a keychain-backed secret that has not been flushed yet.

 A model whose secret lives in the keychain cannot say "the user emptied the
 field" with `nil`: `nil` is also what a model nobody has edited carries, and
 flushing that one has to leave the stored secret alone. Telling the two apart
 is what this type is for, so an emptied field deletes the item instead of
 falling back to it forever. */
nonisolated enum PendingKeychainSecret: Sendable, Equatable, Hashable {
	/// Nothing is outstanding: the keychain item stands as it is.
	case unchanged
	/// A secret the user typed, waiting to be written.
	case set(String)
	/// The field was emptied: the keychain item goes when the edit is flushed.
	case cleared

	/// The edit a field that always knows its own contents makes, where an
	/// empty field means the secret is gone.
	static func edited(_ text: String) -> Self {
		text.isEmpty ? .cleared : .set(text)
	}

	/// `nil` means the secret is gone, so it clears rather than doing nothing.
	/// So does an empty string: a field holding no characters is a field the
	/// user emptied, and writing `""` back would leave a keychain item behind
	/// that answers every later read with a password nobody typed.
	init(_ value: String?) {
		self = value.map(Self.edited) ?? .cleared
	}

	/// The secret this edit resolves to, `stored` standing in when nothing is
	/// outstanding.
	func value(orStored stored: @autoclosure () -> String?) -> String? {
		switch self {
		case .unchanged: stored()
		case let .set(value): value
		case .cleared: nil
		}
	}

	/// The same secret spelled out, so it survives a move to a keychain item
	/// under another identifier: an untouched secret becomes the stored one.
	func detached(from stored: @autoclosure () -> String?) -> Self {
		guard case .unchanged = self else { return self }
		return stored().map(Self.set) ?? .unchanged
	}
}
