// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Register Account sheet model")
struct AccountRegistrationModelTests {
	private final class Calls {
		var registered: [AccountRegistrationRequest] = []
		var verified: [String] = []
		var verifiedAccounts: [String?] = []
		var announcements: [String] = []
		var stops = 0
		var finishes = 0
	}

	private func model(
		values: AccountRegistrationCapabilityValues? = AccountRegistrationCapabilityValues(),
		calls: Calls = Calls()
	) -> AccountRegistrationModel {
		let model = AccountRegistrationModel(
			networkName: "Example", currentNickname: "ada", values: values, isConnected: true
		)
		model.actions = AccountRegistrationModel.Actions(
			register: { calls.registered.append($0) },
			verify: { code, account in
				calls.verified.append(code)
				calls.verifiedAccounts.append(account)
			},
			stop: { calls.stops += 1 },
			finish: { calls.finishes += 1 },
			problems: { request in
				AccountRegistrationValidation.problems(
					in: request, values: values, currentNickname: "ada", casefold: { $0.lowercased() }
				)
			},
			announce: { calls.announcements.append($0) }
		)
		return model
	}

	@Test("The flow moves from the form to the code, then to success")
	func phaseTransitions() {
		let calls = Calls()
		let model = model(calls: calls)
		model.password = "secret"
		model.passwordConfirmation = "secret"

		model.confirm()
		#expect(model.phase == .submitting)
		#expect(calls.registered == [AccountRegistrationRequest(account: .currentNickname, email: nil, password: "secret")])
		#expect(model.confirmIsDisabled)

		model.handle(.verificationRequired(account: "ada", serverMessage: "Check email"))
		#expect(model.phase == .code)
		#expect(model.codeServerMessage == "Check email")

		model.code = "4242"
		model.confirm()
		#expect(model.phase == .verifying)
		#expect(calls.verified == ["4242"])

		model.handle(.succeeded(account: "ada", serverMessage: "", credentialsSaved: true))
		#expect(model.phase == .succeeded(account: "ada", credentialsSaved: true))
		#expect(model.password.isEmpty)

		model.confirm()
		#expect(calls.finishes == 1)
	}

	@Test("A refusal lands under the field it concerns, or at the top")
	func fieldErrorRouting() {
		let model = model()
		model.password = "pw"
		model.passwordConfirmation = "pw"
		model.confirm()

		model.handle(.failed(.weakPassword, serverMessage: "too weak"))
		#expect(model.phase == .form)
		#expect(model.fieldErrors[.password] == AccountRegistrationFailure.weakPassword.localizedDescription)
		#expect(model.focusRequest == .password)

		model.confirm()
		model.handle(.failed(.temporarilyUnavailable, serverMessage: "later"))
		#expect(model.shownGeneralError == AccountRegistrationFailure.temporarilyUnavailable.localizedDescription)
		#expect(model.generalServerMessage == "later")
	}

	/// A model whose code step is up, with a code typed and sent.
	private func verifyingModel(calls: Calls = Calls()) -> AccountRegistrationModel {
		let model = model(calls: calls)
		model.handle(.verificationRequired(account: "lovelace", serverMessage: ""))
		model.code = "1"
		model.confirm()
		return model
	}

	@Test("A wrong code can be corrected, for the account the code was sent for")
	func wrongCodeCanBeRetried() {
		let calls = Calls()
		let model = verifyingModel(calls: calls)

		model.handle(.failed(.invalidCode, serverMessage: nil))
		#expect(model.phase == .code)
		#expect(model.fieldErrors[.code] == AccountRegistrationFailure.invalidCode.localizedDescription)

		model.code = "2"
		model.confirm()
		#expect(model.phase == .verifying)
		#expect(model.fieldErrors.isEmpty)
		#expect(calls.verified == ["1", "2"])
		#expect(calls.verifiedAccounts == ["lovelace", "lovelace"])

		model.handle(.succeeded(account: "lovelace", serverMessage: "", credentialsSaved: false))
		#expect(model.phase == .succeeded(account: "lovelace", credentialsSaved: false))
	}

	@Test("A failure that is not about the code keeps the code step", arguments: [
		AccountRegistrationFailure.timedOut, .disconnected, .notConnected, .temporarilyUnavailable,
	])
	func otherFailuresKeepTheCodeStep(_ failure: AccountRegistrationFailure) {
		let model = verifyingModel()

		model.handle(.failed(failure, serverMessage: "later"))
		#expect(model.phase == .code)
		#expect(model.fieldErrors.isEmpty)
		#expect(model.generalError == failure.localizedDescription)
		#expect(model.generalServerMessage == "later")

		// The connection can also go while the code is still being typed.
		model.handle(.failed(.disconnected, serverMessage: nil))
		#expect(model.phase == .code)

		model.confirm()
		#expect(model.generalError == nil)
	}

	@Test("A connection already signed in has no use for the code")
	func alreadyAuthenticatedReturnsToTheForm() {
		let model = verifyingModel()
		model.handle(.failed(.alreadyAuthenticated, serverMessage: nil))
		#expect(model.phase == .form)
		#expect(model.shownGeneralError == AccountRegistrationFailure.alreadyAuthenticated.localizedDescription)
	}

	@Test("A cancellation goes back one step")
	func cancellationGoesBackOneStep() {
		let model = verifyingModel()
		model.handle(.cancelled)
		#expect(model.phase == .code)
		model.handle(.cancelled)
		#expect(model.phase == .form)
	}

	@Test("Stop works when the session has no flow left to stop")
	func stopWithAnIdleSession() {
		let session = TestServerSession()
		let sheet = AccountRegistrationSheet(session: session)
		sheet.model.handle(.verificationRequired(account: "ada", serverMessage: ""))
		sheet.model.code = "1"
		sheet.model.actions.verify = { _, _ in }
		sheet.model.confirm()
		#expect(sheet.model.phase == .verifying)

		sheet.model.stop()
		#expect(sheet.model.phase == .code)
		withExtendedLifetime(session) {}
	}

	@Test("The first problem on the form is the one announced")
	func announcesTheFirstProblem() {
		var values = AccountRegistrationCapabilityValues()
		values.emailRequired = true
		let calls = Calls()
		let model = model(values: values, calls: calls)

		model.confirm()

		#expect(calls.announcements == [AccountRegistrationValidation.emailRequired.localizedDescription])
		#expect(model.focusRequest == .email)
	}

	@Test("Local problems are shown only after a submission")
	func validationAfterSubmit() {
		let calls = Calls()
		let model = model(calls: calls)
		model.password = "a"
		model.passwordConfirmation = "b"

		#expect(model.fieldErrors.isEmpty)
		#expect(model.confirmIsDisabled == false)

		model.confirm()
		#expect(model.fieldErrors[.password] == AccountRegistrationValidation.passwordMismatch.localizedDescription)
		#expect(calls.registered.isEmpty)
		#expect(model.phase == .form)
	}

	@Test("Without custom account names the account is read-only and sent as a star")
	func readOnlyAccount() {
		let model = model()
		model.accountName = "lovelace"

		#expect(model.accountIsEditable == false)
		#expect(model.request.account == .currentNickname)

		var custom = AccountRegistrationCapabilityValues()
		custom.customAccountName = true
		let editable = self.model(values: custom)
		editable.accountName = "lovelace"
		#expect(editable.accountIsEditable)
		#expect(editable.request.account == .named("lovelace"))
		editable.accountName = "ADA"
		#expect(editable.request.account == .currentNickname)
	}

	@Test("The email caption follows the server's rules")
	func emailCaption() {
		var required = AccountRegistrationCapabilityValues()
		required.emailRequired = true

		#expect(model(values: required).emailRequirement == .required)
		#expect(model().emailRequirement == .optional)
		#expect(model(values: nil).emailRequirement == .requiredBySomeServers)
	}

	@Test("Stop cancels the flow, and the cancellation returns to the form")
	func stopCancels() {
		let calls = Calls()
		let model = model(calls: calls)
		model.password = "secret"
		model.passwordConfirmation = "secret"
		model.confirm()

		model.stop()
		model.handle(.cancelled)

		#expect(calls.stops == 1)
		#expect(model.phase == .form)
		#expect(model.phase.isInFlight == false)
	}
}
