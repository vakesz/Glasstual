// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	func autoConnect(withDelay delay: UInt, afterWakeUp: Bool) {
		reconnect.connectDelay = delay
		if afterWakeUp {
			autoConnectAfterWakeUp()
		} else {
			autoConnect()
		}
	}

	func autoConnect() {
		scheduleConnection(after: reconnect.connectDelay, action: autoConnectPerformConnect)
	}

	func autoConnectPerformConnect() {
		guard isConnecting == false, isConnected == false else { return }
		connect()
	}

	func autoConnectAfterWakeUp() {
		if reconnect.connectDelay > 0 {
			printDebugInformation(toConsole: String(localized: .IRC.delayingAutoConnectForSeconds(arg1: reconnect.connectDelay)))
		}
		scheduleConnection(after: reconnect.connectDelay, action: autoConnectAfterWakeUpPerformConnect)
	}

	func autoConnectAfterWakeUpPerformConnect() {
		guard isConnecting == false, isConnected == false else { return }
		reconnect.isEnabledForSleepMode = true
		connect(.reconnect)
	}

	func cancelScheduledConnection() {
		scheduled.cancelConnection()
	}

	private func scheduleConnection(after delay: UInt, action: @escaping @MainActor () -> Void) {
		cancelScheduledConnection()
		guard isTerminating == false else { return }

		guard delay > 0 else {
			action()
			return
		}

		scheduled.connection = Task { [weak self] in
			try? await Task.sleep(for: .seconds(delay))

			guard Task.isCancelled == false, let self else { return }

			scheduled.connection = nil
			action()
		}
	}
}
