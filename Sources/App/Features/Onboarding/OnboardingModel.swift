// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol
import Observation
import os
import UserNotifications

private let onboardingLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "OnboardingModel"
)

struct OnboardingNotificationAuthorization {
	let currentStatus: () async -> UNAuthorizationStatus
	let request: () async throws -> Bool

	static let live = OnboardingNotificationAuthorization(
		currentStatus: {
			await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
		},
		request: {
			try await UNUserNotificationCenter.current().requestAuthorization(
				options: [.alert, .sound, .providesAppNotificationSettings]
			)
		}
	)
}

enum OnboardingStep: Int, CaseIterable, Identifiable {
	case identity
	case appearance
	case interaction
	case notifications
	case network
	case summary

	var id: Self {
		self
	}

	var title: LocalizedStringResource {
		switch self {
		case .identity: .Onboarding.welcomeToGlasstual
		case .appearance: .Onboarding.lookAndFeel
		case .interaction: .Onboarding.howGlasstualAsks
		case .notifications: .Onboarding.stepNotifications
		case .network: .Onboarding.yourFirstNetwork
		case .summary: .Onboarding.summary
		}
	}

	var subtitle: LocalizedStringResource {
		switch self {
		case .identity: .Onboarding.glasstualIsAnIrcClientBuilt
		case .appearance: .Onboarding.chooseHowConversationsAreDisplayed
		case .interaction: .Onboarding.chooseHowQuestionsAppear
		case .notifications: .Onboarding.chooseWhatGlasstualShouldTell
		case .network: .Onboarding.pickANetworkToJoin
		case .summary: .Onboarding.summaryReviewYourChoices
		}
	}

	/// Identity is what every later step is written into, and the summary is
	/// the review of what was chosen, so neither can be passed over.
	var isSkippable: Bool {
		self != .identity && self != .summary
	}
}

/// Why the onboarding window is open, which decides what it asks.
enum OnboardingPurpose {
	/// Nothing is set up yet: every step is offered, and the settings the
	/// accepted ones chose are applied.
	case firstLaunch
	/// Glasstual is in use and the window came from the menu: it adds one
	/// connection and changes no setting.
	case addNetwork

	var steps: [OnboardingStep] {
		switch self {
		case .firstLaunch: OnboardingStep.allCases
		case .addNetwork: [.network, .summary]
		}
	}
}

@MainActor
@Observable
final class OnboardingModel {
	let purpose: OnboardingPurpose
	let settings: OnboardingSettings
	let networkPicker: OnboardingNetworkPickerModel
	private let notificationAuthorization: OnboardingNotificationAuthorization
	@ObservationIgnored private var authorizationTask: Task<Void, Never>?

	isolated deinit { authorizationTask?.cancel() }

	/// What the accepted steps chose. Everything onboarding applies on the way
	/// out is read from here and nowhere else.
	private(set) var accepted = OnboardingAcceptedSteps()

	private(set) var currentStep: OnboardingStep
	private(set) var movesForward = true
	var notificationPermissionMessage: LocalizedStringResource = .Onboarding.glasstualWillAskMacosForPermission
	var notificationPermissionSymbol = "bell.badge"

	/// Shown on the summary step while the choices are being applied and the
	/// first connection created, so Finish is not a window that just vanishes.
	private(set) var isCompleting = false

	/// The one failure onboarding cannot show beside a field: the application
	/// was not ready to create the connection. Presented as an alert, and
	/// cleared when the person dismisses it so Finish can be tried again.
	var completionFailure: String?

	/// Drives the alert the failure is shown in; dismissing it clears the
	/// failure so Finish can be pressed again.
	var isCompletionFailurePresented: Bool {
		get { completionFailure != nil }
		set {
			if newValue == false {
				completionFailure = nil
			}
		}
	}

	private var finished = false
	private let createConnection: @MainActor (ServerConfig, Bool) -> Bool
	private let applySettings: @MainActor (OnboardingModel) -> Void
	private let markCompleted: @MainActor () -> Void

	/// Whether a launch with `sessionCount` configured connections is a first one.
	static func shouldPresentOnLaunch(sessionCount: Int) -> Bool {
		SettingsKeys.Identity.onboardingCompleted.value == false && sessionCount == 0
	}

	/// Seeded from the settings the flow writes back to, so the first step
	/// already shows whatever the person has set elsewhere.
	convenience init(dependencies: OnboardingDependencies) {
		let settings = OnboardingSettings()
		settings.identity.nickname = SettingsKeys.Identity.nickname.detachedValue
		settings.identity.realName = SettingsKeys.Identity.realName.detachedValue
		settings.appearance.textSize = OnboardingTextSize(fontSize: dependencies.theme.theme.fontSize)
		settings.appearance.preferredAppearance = SettingsKeys.Appearance.preferredAppearance.value
		settings.interaction = SettingsKeys.Interaction.style.value

		let sessionCount = dependencies.chatSession()?.sessions.count ?? 0
		self.init(
			purpose: Self.shouldPresentOnLaunch(sessionCount: sessionCount) ? .firstLaunch : .addNetwork,
			settings: settings,
			createConnection: { Self.createSession($0, connectWhenFinished: $1, using: dependencies) },
			applySettings: { Self.applyAcceptedSettings($0, using: dependencies) }
		)
	}

	/// Everything the flow reaches outside itself is passed in, so a test can
	/// drive the whole thing without a chat session, settings or a window. A
	/// flow given nowhere to create a connection reports that it could not, and
	/// one given nowhere to apply settings changes none.
	init(
		purpose: OnboardingPurpose = .firstLaunch,
		settings: OnboardingSettings,
		networkPicker: OnboardingNetworkPickerModel = OnboardingNetworkPickerModel(),
		notificationAuthorization: OnboardingNotificationAuthorization = .live,
		createConnection: (@MainActor (ServerConfig, Bool) -> Bool)? = nil,
		applySettings: (@MainActor (OnboardingModel) -> Void)? = nil,
		markCompleted: (@MainActor () -> Void)? = nil
	) {
		self.purpose = purpose
		currentStep = purpose.steps[0]
		self.settings = settings
		self.networkPicker = networkPicker
		self.notificationAuthorization = notificationAuthorization
		self.createConnection = createConnection ?? { _, _ in false }
		self.applySettings = applySettings ?? { _ in }
		self.markCompleted = markCompleted ?? { SettingsKeys.Identity.onboardingCompleted.value = true }
		if purpose == .addNetwork {
			networkPicker.updateDefaultNickname(ServerConfig().nickname)
		}
	}

	// MARK: - The current step

	private var steps: [OnboardingStep] {
		purpose.steps
	}

	private var stepIndex: Int {
		steps.firstIndex(of: currentStep) ?? 0
	}

	var title: LocalizedStringResource {
		purpose == .addNetwork && currentStep == .network ? .Onboarding.addANetwork : currentStep.title
	}

	var subtitle: LocalizedStringResource {
		purpose == .addNetwork && currentStep == .network ? .Onboarding.chooseTheNetworkToAdd : currentStep.subtitle
	}

	/// Whether the step can be passed over. Adding a network is all the window
	/// is for when it was opened to do that.
	var canSkip: Bool {
		purpose == .firstLaunch && currentStep.isSkippable
	}

	var isFirstStep: Bool {
		currentStep == steps.first
	}

	var isLastStep: Bool {
		currentStep == steps.last
	}

	var primaryButtonTitle: LocalizedStringResource {
		isLastStep ? .Onboarding.windowChromeFinish : .Onboarding.windowChromeContinue
	}

	var progressDescription: LocalizedStringResource {
		.Onboarding.windowChromeStep(stepIndex + 1, steps.count)
	}

	// MARK: - Validation

	/// The complaint to show under the nickname field, or `nil` when it holds a
	/// nickname the server will accept.
	var nicknameProblem: String? {
		let nickname = settings.identity.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
		if nickname.isEmpty {
			return String(localized: .Onboarding.stepWelcomeAndIdentityNicknameRequired)
		}
		return nickname.isHostmaskNickname ? nil : CommonValidationStrings.invalidNickname
	}

	var alternateNicknameProblem: String? {
		let alternate = settings.identity.alternateNickname.trimmingCharacters(in: .whitespacesAndNewlines)
		guard alternate.isEmpty == false else { return nil }
		return alternate.isHostmaskNickname ? nil : CommonValidationStrings.invalidNickname
	}

	/// The same rule the server properties sheet applies, so a real name
	/// accepted here is not refused the first time that sheet is saved.
	var realNameProblem: String? {
		ServerPropertiesValidation.isRealName(settings.identity.realName)
			? nil
			: CommonValidationStrings.invalidRealName
	}

	/// Drives the primary button. Nothing is rejected after the fact, so every
	/// step either shows what is wrong beside the field or lets Continue work.
	var isCurrentStepValid: Bool {
		switch currentStep {
		case .identity:
			nicknameProblem == nil && alternateNicknameProblem == nil && realNameProblem == nil
		case .network:
			networkPicker.isValid && (purpose == .firstLaunch || networkPicker.hasSelection)
		case .appearance, .interaction, .notifications, .summary:
			true
		}
	}

	// MARK: - Navigation

	func moveBack() {
		_ = move(by: -1)
	}

	/// Shows the step `offset` away, or returns `false` when there is none.
	private func move(by offset: Int) -> Bool {
		let index = stepIndex + offset
		guard steps.indices.contains(index) else { return false }
		movesForward = offset > 0
		currentStep = steps[index]
		prepareCurrentStep()
		return true
	}

	/// Accepts the current step. Returns `true` when the last step was accepted
	/// and the collected settings are ready to be applied.
	func advance() -> Bool {
		guard isCurrentStepValid else { return false }

		acceptCurrentStep()
		return move(by: 1) == false
	}

	/// Moves past the current step without accepting it, and drops anything an
	/// earlier visit to it had accepted.
	func skip() {
		guard canSkip else { return }

		switch currentStep {
		case .appearance: accepted.appearance = nil
		case .interaction: accepted.interaction = nil
		case .notifications: accepted.notifications = nil
		case .network: accepted.network = nil
		case .identity, .summary: break
		}

		_ = move(by: 1)
	}

	private func prepareCurrentStep() {
		/* The notifications step reads the permission from its own view task,
		 which starts when the step appears and stops when it goes, so nothing
		 reads it here. */
		if currentStep == .network, purpose == .firstLaunch {
			networkPicker.updateDefaultNickname(settings.identity.nickname)
		}
	}

	/// Waits for the permission prompt the notifications step raised, so the
	/// window cannot close out from under a dialog the system is still showing.
	func completePendingWork() async {
		await authorizationTask?.value
	}

	func refreshNotificationPermission() async {
		guard !finished, !Task.isCancelled else { return }
		let authorizationStatus = await notificationAuthorization.currentStatus()
		guard !finished, !Task.isCancelled else { return }

		switch authorizationStatus {
		case .authorized, .provisional:
			notificationPermissionMessage = .Onboarding.notificationsAreAllowedForGlasstual
			notificationPermissionSymbol = "bell.badge.fill"
		case .denied:
			notificationPermissionMessage = .Onboarding.notificationsAreTurnedOffForGlasstual
			notificationPermissionSymbol = "bell.slash"
		default:
			notificationPermissionMessage = .Onboarding.glasstualWillAskMacosForPermission
			notificationPermissionSymbol = "bell.badge"
		}
	}

	// MARK: - Accepting a step

	/// A step is accepted by handing over the value it was editing; the network
	/// step adds what its picker answered, which is not on screen anywhere.
	private func acceptCurrentStep() {
		switch currentStep {
		case .identity:
			settings.identity.trimWhitespace()
			accepted.identity = settings.identity
		case .appearance:
			accepted.appearance = settings.appearance
		case .interaction:
			accepted.interaction = settings.interaction
		case .notifications:
			accepted.notifications = settings.notifications
			requestNotificationAuthorization()
		case .network:
			networkPicker.chooseTypedNetwork()
			settings.network.serverConfig = networkPicker.serverConfig()
			settings.network.channelsToJoin = networkPicker.channelsToJoin
			accepted.network = settings.network
		case .summary:
			break
		}
	}

	private func requestNotificationAuthorization() {
		guard !finished, settings.notifications.notifyAboutMentions, authorizationTask == nil else { return }
		let authorization = notificationAuthorization
		authorizationTask = Task { [weak self] in
			defer { self?.authorizationTask = nil }
			guard !Task.isCancelled else { return }
			do {
				_ = try await authorization.request()
				guard !Task.isCancelled else { return }
				await self?.refreshNotificationPermission()
			} catch is CancellationError {
				// Leaving onboarding cancels its pending work.
			} catch {
				guard !Task.isCancelled else { return }
				onboardingLogger.error(
					"Notifications failed to authorize: \(error.localizedDescription, privacy: .public)"
				)
			}
		}
	}

	// MARK: - Leaving onboarding

	/** Applies what the accepted steps chose and creates the first connection.

	 Returns `true` when the window should close. A connection that could not be
	 created leaves onboarding open and unmarked, so Finish can be pressed
	 again once the application has finished starting up. */
	func finish() async -> Bool {
		guard finished == false else { return true }

		isCompleting = true
		defer { isCompleting = false }

		/* The notifications step raises the system permission prompt in a task
		 of its own; closing the window while it is still up would leave the
		 answer landing on a dismissed scene. */
		await completePendingWork()

		/* The title-bar close button still works while this runs, and closing
		 the window is a dismissal that answers onboarding on its own. */
		guard finished == false else { return true }

		if let connection = acceptedConnection {
			guard createConnection(connection.config, connection.connectWhenFinished) else {
				completionFailure = String(localized: .Onboarding.connectionUnavailable)
				return false
			}
		}

		if purpose == .firstLaunch {
			applySettings(self)
		}
		markCompleted()
		finished = true
		return true
	}

	/** "Set Up Later", Escape, and the title-bar close button.

	 Nothing the person typed is applied, but the fact that they answered is
	 recorded, because an unmarked onboarding presents itself at every
	 launch. */
	func setUpLater() {
		guard finished == false else { return }

		finished = true
		authorizationTask?.cancel()
		authorizationTask = nil
		markCompleted()
	}

	/// The connection the accepted steps describe, and whether to connect it at
	/// once. `nil` when no network was chosen, which is a supported answer.
	private var acceptedConnection: (config: ServerConfig, connectWhenFinished: Bool)? {
		guard let network = accepted.network, var config = network.serverConfig else { return nil }

		switch purpose {
		case .firstLaunch:
			guard let identity = accepted.identity else { return nil }
			config.nickname = identity.nickname
			config.realName = identity.realName
			config.alternateNicknames = identity.alternateNickname.isEmpty ? [] : [identity.alternateNickname]
		case .addNetwork:
			// A new configuration already carries the names in Settings.
			break
		}
		config.autoConnect = network.connectWhenFinished
		config.conversationList = network.channelsToJoin.map(ConversationConfig.seed(withName:))

		return (config, network.connectWhenFinished)
	}

	static func applyAcceptedSettings(_ model: OnboardingModel, using dependencies: OnboardingDependencies) {
		if let identity = model.accepted.identity {
			SettingsKeys.Identity.nickname.value = identity.nickname
			SettingsKeys.Identity.realName.value = identity.realName
		}
		if let appearance = model.accepted.appearance {
			dependencies.theme.apply(appearance.theme)
			if SettingsKeys.Appearance.preferredAppearance.value != appearance.preferredAppearance {
				SettingsKeys.Appearance.preferredAppearance.value = appearance.preferredAppearance
				dependencies.settingsReloads.perform(.appearance)
			}
		}
		if let interaction = model.accepted.interaction {
			SettingsKeys.Interaction.style.value = interaction
		}
		if let notifications = model.accepted.notifications {
			SettingsKeys.Notifications.notifyAboutMentions.value = notifications.notifyAboutMentions
			SettingsKeys.Notifications.soundIsMuted.value = notifications.playSounds == false
		}
	}

	private static func createSession(
		_ config: ServerConfig,
		connectWhenFinished: Bool,
		using dependencies: OnboardingDependencies
	) -> Bool {
		guard let chatSession = dependencies.chatSession(), let mainWindow = dependencies.mainWindow() else {
			onboardingLogger.error("Cannot create a connection before the chat session is ready")
			return false
		}

		let session = chatSession.createSession(with: config)
		mainWindow.expandSession(session)
		chatSession.save()
		_ = mainWindow.reloadLoadingScreen()

		if connectWhenFinished {
			session.connect()
		}

		session.selectFirstConversation()
		return true
	}
}
