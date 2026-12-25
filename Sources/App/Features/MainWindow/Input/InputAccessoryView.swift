// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

struct InputAccessoryView: View {
	let model: InputAccessoryModel
	let cancelReply: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		VStack(alignment: .leading, spacing: UISpacing.tight) {
			if let reply = model.reply {
				replyBanner(reply)
					.transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
			}

			if model.typingNicknames.isEmpty == false {
				typingRow
					.transition(.opacity)
			}
		}
		.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.hasContent)
	}

	private func replyBanner(_ reply: InputReply) -> some View {
		HStack(spacing: UISpacing.tight) {
			Image(systemName: reply.privateRecipient == nil ? "arrowshape.turn.up.left" : "lock.fill")
				.font(.subheadline.weight(.medium))
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)

			replyLabel(reply)

			Spacer(minLength: UISpacing.tight)

			Button(String(localized: .MainWindow.cancelReply), systemImage: "xmark.circle.fill", action: cancelReply)
				.labelStyle(.iconOnly)
				.buttonStyle(.plain)
				.foregroundStyle(.secondary)
				.help(String(localized: .MainWindow.cancelReply))
				.accessibilityIdentifier(AccessibilityIdentifier.inputReplyCancel)
		}
		.padding(.horizontal, UISpacing.wide)
		.frame(minHeight: InputBarLayout.replyBannerHeight)
		.inputAccessorySurface()
	}

	/** The banner's own text, with the message it is quoting as its tooltip.

	 Only where there is one to show: `help("")` installs an empty tooltip,
	 which AppKit draws as an empty yellow box over the banner. */
	@ViewBuilder
	private func replyLabel(_ reply: InputReply) -> some View {
		let label = Text(replyText(reply))
			.font(.subheadline)
			.lineLimit(1)
			.truncationMode(.tail)
			.accessibilityIdentifier(
				reply.privateRecipient == nil
					? AccessibilityIdentifier.inputReplyBanner
					: AccessibilityIdentifier.inputPrivateReplyBanner
			)

		if let excerpt = reply.excerpt {
			label.help(excerpt)
		} else {
			label
		}
	}

	private func replyText(_ reply: InputReply) -> AttributedString {
		let target = switch reply {
		case let .message(_, nickname, _): InputAccessoryView.replyTarget(nickname)
		case let .privately(recipient, _, _): String(localized: .MainWindow.replyingPrivatelyTo(recipient))
		}
		var result = AttributedString(target)
		result.font = .subheadline.bold()

		if let excerpt = reply.excerpt {
			var suffix = AttributedString(localized: .MainWindow.inputBarReplyBannerExcerpt(
				excerpt.replacingOccurrences(of: "\n", with: " ")
			))
			suffix.font = .subheadline
			suffix.foregroundColor = .secondary
			result.append(suffix)
		}

		return result
	}

	private var typingRow: some View {
		HStack(spacing: UISpacing.tight) {
			/* The dots pulse forever, which is exactly what Reduce Motion asks
			 an interface not to do; the row itself still says who is typing. */
			Image(systemName: "ellipsis")
				.font(.subheadline.bold())
				.symbolEffect(
					.variableColor.cumulative.reversing,
					options: .repeating,
					isActive: reduceMotion == false
				)
				.accessibilityHidden(true)
			Text(InputAccessoryView.typingCaption(for: model.typingNicknames))
				.font(.subheadline)
				.lineLimit(1)
				.truncationMode(.tail)
		}
		.foregroundStyle(.secondary)
		.padding(.horizontal, UISpacing.wide)
		.frame(minHeight: InputBarLayout.typingRowHeight)
		.help(model.typingNicknames.formatted(.list(type: .and)))
	}
}

extension InputAccessoryView {
	/// Whom the draft replies to, or the stand-in when the reply carries no name.
	static func replyTarget(_ nickname: String?) -> String {
		let recipient = nickname.flatMap { $0.isEmpty ? nil : $0 }
			?? String(localized: .MainWindow.inputBarReplyBannerMessage)
		return String(localized: .MainWindow.inputBarReplyBannerReplying(recipient))
	}

	/// One, two, or a count: the caption names the people it can name.
	static func typingCaption(for nicknames: [String]) -> String {
		precondition(nicknames.isEmpty == false, "Typing captions require at least one nickname")

		switch nicknames.count {
		case 1:
			return String(localized: .MainWindow.isTyping(nicknames[0]))
		case 2:
			return String(localized: .MainWindow.areTyping(nicknames[0], nicknames[1]))
		default:
			return String(localized: .MainWindow.typingCount(nicknames.count))
		}
	}
}
