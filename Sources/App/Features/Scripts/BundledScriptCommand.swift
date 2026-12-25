// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause
//
// The emoticons are those of "moti", a script by Noah "Brisk" Darville-Jennings
// (http://www.noahdj.ca/), heavily modified by Winston Weinert
// (https://github.com/winny-).

import Foundation

/// What a bundled command does with the line it was given.
nonisolated enum BundledScriptReply: Equatable, Sendable {
	/// Sent to the conversation the command was typed in.
	case message(String)
	/// Shown only to the person who typed the command.
	case usage(String)
}

/** The two commands Glasstual ships in place of a script file.

 They are catalogued beside the user's own scripts, so one of those may take
 either name. */
nonisolated enum BundledScriptCommand: String, CaseIterable, Sendable {
	case date
	case moti

	/// Both commands answer into a conversation, so neither does anything
	/// without one.
	func reply(to input: String) -> BundledScriptReply {
		switch self {
		case .date:
			.message("The date & time is currently: " + Date.now.formatted(date: .complete, time: .standard))
		case .moti:
			Self.emoticon(named: input.trimmingCharacters(in: .whitespaces))
		}
	}

	private static func emoticon(named name: String) -> BundledScriptReply {
		if let emoticon = emoticons.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
			return .message(emoticon.text)
		}

		return .usage(String(localized: .Scripts.motiUsage(emoticons.map(\.name).joined(separator: ", "))))
	}

	static let emoticons: [(name: String, text: String)] = [
		("angel", "☜(⌒▽⌒)☞"),
		("angry", "ಠ╭╮ಠ  "),
		("angry2", "ಥ_ಥ"),
		("angry3", "ಠ_ಠ"),
		("cheers", "（ ^_^）o自自o（^_^ ） ＣＨＥＥＲＳ！"),
		("cheers2", "（ ^_^）o自自o（^_^ ） ＫＡＮＰＡＩ！"),
		("darude", "┗(-_- )┓┗(-_-)┛┏( -_-)┛ ┗(-_- )┓┗(-_-)┛┏( -_-)┛"),
		("doit", "(☞ﾟヮﾟ)☞"),
		("doitrev", "☜(ﾟヮﾟ☜)"),
		("doit2", "(☞ﾟヮﾟ)☞  ＤＯ　ＩＴ！"),
		("dongers", "ヽ༼ຈل͜ຈ༽ﾉ raise your dongers ヽ༼ຈل͜ຈ༽ﾉ"),
		("finger", "(◕_◕)┌∩┐"),
		("fistu", "し(*･∀･)／♡＼(･∀･*) ＢＲＯ　ＦＩＳＴＵ"),
		("frown", "(◕︵◕)"),
		("fusro", "(╯°O°）╯FUS RO DAH!"),
		("gary", "ᕕ( ᐛ )ᕗ"),
		("give", "༼ つ ◕_◕ ༽つ ＧＩＶＥ　ＨＵＧＳ"),
		("glare", "Ò_Ó"),
		("happy", "{◕ ◡ ◕}"),
		("happy2", "^ㅂ^"),
		("happy3", "^_^"),
		("hug", "(>^^)> <(^^<)"),
		("idc", "（　´_ゝ`）"),
		("kira", "(ﾉゝ∀･)~キラッ☆"),
		("leface", "( ͡° ͜ʖ ͡°)"),
		("love", "(｡♥‿♥｡)"),
		("nonowa", "のヮの"),
		("orly", "d[ ๏ _ ◉ ]b"),
		("orly2", "d[ ๏ _ ◉ ]b   Ｏ　ＲＬＹ？"),
		("panic", "╱o╲"),
		("ridic", "(╯°□°）╯︵ ┻━┻ ＴＨＩＳ　ＩＳ　ＲＩＤＩＣＵＬＯＵＳ"),
		("shock", "◉_◉"),
		("shock2", "Σ(ﾟДﾟ)"),
		("shrug", "┐('～`)┌"),
		("shrug2", "┐('～`；)┌"),
		("shrug3", "¯\\_(ツ)_/¯"),
		("smile", "(•‿•)"),
		("smile2", "(｡◕‿◕｡)"),
		("sorry", "m( _  _ )m"),
		("sorry2", "m( _  _ )m  ＧＯＭＥＮ　ＫＵＤＡＳＡＩ．"),
		("tableflip", "(╯°□°）╯︵ ┻━┻"),
		("wave", "<o/"),
		("wave2", ".o/"),
		("wink", "ᕋ꒪⍹꒡ᕈ"),
		("wink2", " ~_^ "),
		("yay", "º╲˚\\╭ᴖ_ᴖ╮/˚╱º   ＹＡＹ！"),
		("zzz", "┌[；`||～,]┐  ｚｚＺ"),
	]
}
