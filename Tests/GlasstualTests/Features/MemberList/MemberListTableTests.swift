// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Native member list", .serialized)
struct MemberListTableTests {
	@Test("Selection is native, supports multiple members, and never opens a profile")
	func selectionDoesNotPresentProfile() {
		let fixture = Fixture(count: 4)
		defer { fixture.window.close() }
		let table = fixture.controller.tableView
		table.selectRowIndexes(IndexSet([1, 2]), byExtendingSelection: false)
		#expect(fixture.model.selectedMemberIDs == Set(fixture.members.prefix(2).map(\.id)))
		#expect(fixture.model.memberShowingProfile == nil)
		#expect(fixture.controller.tableView(table, shouldSelectRow: 0) == false)
	}

	@Test("An open profile follows the member under the pointer without moving selection")
	func scrollingRetargetsOnlyAnOpenProfile() {
		let fixture = Fixture(count: 4)
		defer { fixture.window.close() }
		let first = fixture.members[0]
		let second = fixture.members[1]
		fixture.model.selectedMemberIDs = [first.id]
		let point = fixture.point(on: 2)

		fixture.controller.followProfile(at: point)
		#expect(fixture.model.memberShowingProfile == nil)
		fixture.model.showProfile(for: first.id)
		fixture.controller.followProfile(at: point)
		#expect(fixture.model.memberShowingProfile == second.id)
		#expect(fixture.model.selectedMemberIDs == [first.id])

		fixture.controller.followProfile(at: fixture.point(on: 0))
		#expect(fixture.model.memberShowingProfile == second.id)
		fixture.controller.followProfile(at: NSPoint(x: -10, y: 40))
		#expect(fixture.model.memberShowingProfile == second.id)

		fixture.controller.followsProfileOnScroll = false
		fixture.controller.followProfile(at: fixture.point(on: 3))
		#expect(fixture.model.memberShowingProfile == second.id)
	}

	/** The profile points at the row it describes, follows the member to
	 another row, and its closing only tells the model: selection stays. */
	@Test("The profile popover is anchored to the member's row and its closing leaves selection alone")
	func profilePopoverIsAnchoredToTheRow() throws {
		let fixture = Fixture(count: 4)
		defer { fixture.window.close() }
		fixture.presentOffscreen()
		let presenter = fixture.controller.profilePresenter
		let first = fixture.members[0]
		let second = fixture.members[1]
		fixture.model.selectedMemberIDs = [first.id]
		fixture.model.showProfile(for: first.id)
		presenter.present(fixture.model.memberShowingProfile)
		let popover = try #require(presenter.popover)
		#expect(try popover.positioningRect == fixture.controller.tableView.rect(ofRow: #require(fixture.controller.row(for: first.id))))

		fixture.model.showProfile(for: second.id)
		presenter.present(fixture.model.memberShowingProfile)
		#expect(presenter.popover === popover)
		#expect(try popover.positioningRect == fixture.controller.tableView.rect(ofRow: #require(fixture.controller.row(for: second.id))))

		presenter.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: popover))
		#expect(fixture.model.memberShowingProfile == nil)
		#expect(fixture.model.selectedMemberIDs == [first.id])
		#expect(presenter.popover == nil)

		presenter.present(nil)
		#expect(presenter.popover == nil)
	}

	@Test("Changing selection dismisses an explicitly opened profile")
	func changingSelectionDismissesProfile() {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		fixture.model.selectedMemberIDs = [fixture.members[0].id]
		fixture.model.showProfile(for: fixture.members[0].id)
		fixture.model.selectedMemberIDs = [fixture.members[1].id]
		#expect(fixture.model.memberShowingProfile == nil)
	}

	@Test("A rename keeps identity, selection and profile content current")
	func rowUpdatesPreserveIdentity() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		let identifier = fixture.members[1].id
		fixture.model.selectedMemberIDs = [identifier]
		fixture.model.showProfile(for: identifier)
		var members = fixture.members
		members[1].user.nickname = "renamed"
		fixture.model.membersDidChange(members)
		fixture.controller.update(revision: fixture.model.presentationRevision, selection: [identifier])
		#expect(fixture.model.profileMember?.user.nickname == "renamed")
		#expect(fixture.controller.row(for: identifier) == 2)
		#expect(fixture.controller.tableView.selectedRowIndexes == IndexSet(integer: 2))
		fixture.presentOffscreen()
		let row = NativeTableAccessibility.rows(in: fixture.controller.tableView)[2]
		let entry = try #require(NativeTableAccessibility.descendants(of: row).first { $0.accessibilityRole() == .cell })
		#expect(entry.accessibilityLabel()?.contains("renamed") == true)
		#expect(entry.accessibilityCustomActions()?.first?.name == String(localized: .MemberList.showProfileAction))
	}

	@Test("Exported accessibility rows expose one member description and a working profile action")
	func exportedMemberAccessibility() throws {
		var members = (0 ..< 3).map { Member(user: User(nickname: "member\($0)")) }
		members[1].user.isAway = true
		members[1].user.isBot = true
		members[1].user.account = "registered-account"
		let fixture = Fixture(members: members)
		defer { fixture.window.close() }
		fixture.presentOffscreen()
		let table = fixture.controller.tableView
		table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
		let rows = NativeTableAccessibility.rows(in: table)
		try #require(rows.count == 4)
		let entries = NativeTableAccessibility.descendants(of: rows[2]).filter { $0.accessibilityRole() == .cell }
		try #require(entries.count == 1)
		let entry = try #require(entries.first)
		#expect(entry.accessibilityLabel() == MemberListTableRow.member(members[1]).accessibilityDescription(
			style: fixture.model.presentationStyle
		))
		#expect(entry.accessibilityChildren()?.isEmpty != false)
		let action = try #require(entry.accessibilityCustomActions()?.first)
		#expect(action.name == String(localized: .MemberList.showProfileAction))
		#expect(try NSApp.sendAction(#require(action.selector), to: action.target, from: nil))
		#expect(fixture.model.memberShowingProfile == members[1].id)
		#expect(fixture.model.selectedMemberIDs == [members[0].id])
		#expect(NativeTableAccessibility.isSelected(rows[1]))
		#expect(NativeTableAccessibility.isSelected(rows[2]) == false)
		let headings = NativeTableAccessibility.descendants(of: rows[0]).filter { $0.accessibilityRole() == .cell }
		try #require(headings.count == 1)
		#expect(headings[0].accessibilityLabel()?.isEmpty == false)
		#expect(headings[0].accessibilityCustomActions()?.isEmpty != false)
	}

	@Test("Double click dispatches the configured action for the actual member")
	func doubleClickDispatchesMember() {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		var actedOn: User.ID?
		fixture.controller.performDoubleClick = { actedOn = fixture.model.primaryInteractedMember?.id }
		fixture.model.showProfile(for: fixture.members[0].id)
		fixture.controller.activateMember(at: 2)
		#expect(actedOn == fixture.members[1].id)
		#expect(fixture.model.memberShowingProfile == nil)
		actedOn = nil
		fixture.controller.activateMember(at: 0)
		#expect(actedOn == nil)
	}

	private func returnKey(modifiers: NSEvent.ModifierFlags = [], characters: String = "\r") throws -> NSEvent {
		try #require(NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
			context: nil, characters: characters, charactersIgnoringModifiers: characters,
			isARepeat: false, keyCode: 36
		))
	}

	@Test("Return on the selected member does what a double click does")
	func returnActivatesTheSelectedMember() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		var actedOn: User.ID?
		fixture.controller.performDoubleClick = { actedOn = fixture.model.primaryInteractedMember?.id }
		let table = fixture.controller.tableView
		table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
		try table.keyDown(with: returnKey())
		#expect(actedOn == fixture.members[1].id)
		actedOn = nil
		try table.keyDown(with: returnKey(characters: "\u{3}"))
		#expect(actedOn == fixture.members[1].id)
	}

	@Test("Return with nothing selected, or with Command held, activates nothing")
	func returnNeedsASelectionAndNoCommand() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		var activations = 0
		fixture.controller.performDoubleClick = { activations += 1 }
		let table = fixture.controller.tableView
		table.deselectAll(nil)
		try table.keyDown(with: returnKey())
		#expect(activations == 0)
		table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
		try table.keyDown(with: returnKey(modifiers: .command))
		try table.keyDown(with: returnKey(modifiers: .control))
		try table.keyDown(with: returnKey(modifiers: .option))
		#expect(activations == 0)
	}

	/// Handed over as an event, the key reaches the field's input method: a
	/// dead key or a composed word would lose its first stroke as plain text.
	@Test("A printable key reaches the message field as a key event")
	func printableKeysReachTheMessageField() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: [.titled], backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		let content = try #require(window.contentView)
		let inputBar = try #require(window.inputContentView)
		inputBar.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
		content.addSubview(inputBar)
		content.addSubview(fixture.controller.scrollView)
		var activations = 0
		fixture.controller.performDoubleClick = { activations += 1 }
		let table = fixture.controller.tableView
		table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
		#expect(window.makeFirstResponder(table))

		let key = try #require(NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
			context: nil, characters: "h", charactersIgnoringModifiers: "h",
			isARepeat: false, keyCode: 4
		))
		table.keyDown(with: key)

		#expect(window.firstResponder === window.inputTextField)
		#expect(window.inputTextField.string == "h")
		#expect(activations == 0)
	}

	@Test("A member row offers the configured double-click action after Show Profile, and performing it activates the member")
	func rowOffersTheActivationAction() throws {
		let setting = SettingsKeys.Input.userDoubleClickAction
		let saved = setting.value
		defer { setting.value = saved }
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		var actedOn: User.ID?
		fixture.controller.performDoubleClick = { actedOn = fixture.model.primaryInteractedMember?.id }
		let table = fixture.controller.tableView
		for (action, title) in [
			(UserDoubleClickAction.whois, String(localized: .MemberList.whoisAction)),
			(.startDirectConversation, String(localized: .MemberList.openConversationAction)),
			(.insertTextField, String(localized: .MemberList.insertNicknameAction)),
		] {
			setting.value = action
			let cell = try #require(fixture.controller.tableView(table, viewFor: nil, row: 2) as? MemberListTableCell)
			let actions = try #require(cell.accessibilityCustomActions())
			#expect(actions.map(\.name) == [String(localized: .MemberList.showProfileAction), title])
			actedOn = nil
			let activation = actions[1]
			#expect(try NSApp.sendAction(#require(activation.selector), to: activation.target, from: nil))
			#expect(actedOn == fixture.members[1].id)
		}
	}

	@Test("A section heading offers no member actions")
	func headingOffersNoActions() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		let table = fixture.controller.tableView
		let cell = try #require(fixture.controller.tableView(table, viewFor: nil, row: 0) as? MemberListTableCell)
		#expect(cell.accessibilityCustomActions()?.isEmpty != false)
	}

	@Test("File drops and context menus use the clicked member without selecting them")
	func clickedTargetsStaySeparateFromSelection() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		fixture.model.selectedMemberIDs = [fixture.members[0].id]
		let menu = try #require(fixture.controller.contextMenu(at: 2))
		#expect(menu.items.first?.representedObject as? User.ID == fixture.members[1].id)
		#expect(fixture.model.selectedMemberIDs == [fixture.members[0].id])
		var droppedOn: String?
		fixture.controller.sendFiles = { _, nickname in droppedOn = nickname }
		#expect(fixture.controller.acceptFiles(["/tmp/offered.txt"], at: 2))
		#expect(droppedOn == fixture.members[1].user.nickname)
		#expect(fixture.controller.acceptFiles(["/tmp/offered.txt"], at: 0) == false)
		#expect(fixture.model.selectedMemberIDs == [fixture.members[0].id])
	}

	@Test("A large list creates visible cells and scrolling never rebuilds its rows")
	func largeListKeepsScrollingBounded() {
		let fixture = Fixture(count: 1367)
		defer { fixture.window.close() }
		#expect(fixture.controller.tableView.numberOfRows == 1368)
		_ = fixture.controller.tableView.rowView(atRow: 1, makeIfNecessary: true)
		var availableRows = 0
		fixture.controller.tableView.enumerateAvailableRowViews { _, _ in availableRows += 1 }
		#expect(availableRows > 0)
		#expect(availableRows < 100)
		fixture.model.showProfile(for: fixture.members[0].id)
		let revision = fixture.model.presentationRevision
		for _ in 0 ..< 100 {
			fixture.controller.followProfile(at: fixture.point(on: 3))
		}
		#expect(fixture.model.presentationRevision == revision)
		#expect(fixture.model.memberShowingProfile == fixture.members[2].id)
	}

	@Test("Switching large conversations replaces their member lists without computing join and part differences")
	func largeConversationSwitchesReplaceRows() throws {
		let session = TestServerSession()
		let first = makeConversation(named: "#first", count: 1367, session: session)
		let second = makeConversation(named: "#second", count: 1367, session: session)
		let fixture = Fixture(count: 0)
		defer {
			fixture.model.assign(to: nil)
			fixture.window.close()
		}
		fixture.window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
		fixture.window.order(.below, relativeTo: 0)
		fixture.assign(to: first)
		let firstMember = try #require(fixture.controller.member(at: 1))
		fixture.model.selectedMemberIDs = [firstMember.id]
		fixture.controller.update(revision: fixture.model.presentationRevision, selection: [firstMember.id])
		fixture.model.showProfile(for: firstMember.id)
		fixture.controller.tableView.scrollRowToVisible(900)
		fixture.assign(to: second)
		#expect(fixture.model.sourceIdentifier == second.uniqueIdentifier)
		#expect(fixture.model.selectedMemberIDs.isEmpty)
		#expect(fixture.controller.tableView.selectedRowIndexes.isEmpty)
		#expect(fixture.model.memberShowingProfile == nil)
		#expect(fixture.controller.row(for: firstMember.id) == nil)
		#expect(fixture.controller.scrollView.contentView.bounds.minY == 0)

		let clock = ContinuousClock()
		var samples: [Double] = []
		for index in 0 ..< 10 {
			let conversation = index.isMultiple(of: 2) ? first : second
			let start = clock.now
			fixture.assign(to: conversation)
			fixture.window.displayIfNeeded()
			let elapsed = start.duration(to: clock.now).components
			samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
			#expect(fixture.model.sourceIdentifier == conversation.uniqueIdentifier)
			#expect(fixture.controller.tableView.numberOfRows == 1368)
			#expect((fixture.controller.row(for: firstMember.id) != nil) == (conversation === first))
		}
		samples.sort()
		let report = "Member table: 1367 disjoint members, 10 warm channel switches including layout and display; "
			+ "median \(samples[5]) ms; min \(samples[0]) ms; max \(samples[9]) ms."
		Attachment.record(report, named: "member-channel-switch-benchmark.txt")
		print(report)
		var availableRows = 0
		fixture.controller.tableView.enumerateAvailableRowViews { _, _ in availableRows += 1 }
		#expect(availableRows > 0 && availableRows < 100)
	}

	@Test("Joins and parts in the same conversation preserve selection, profile and the visible member")
	func membershipChangesKeepTheViewport() throws {
		let fixture = Fixture(count: 80)
		defer { fixture.window.close() }
		let table = fixture.controller.tableView
		let clip = fixture.controller.scrollView.contentView
		let member = fixture.members[19]
		fixture.model.selectedMemberIDs = [member.id]
		fixture.model.showProfile(for: member.id)
		clip.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 20).minY + 7))
		fixture.controller.scrollView.reflectScrolledClipView(clip)
		let joined = Member(user: User(nickname: "joined"))

		for members in [[joined] + fixture.members, fixture.members] {
			fixture.model.membersDidChange(members)
			fixture.controller.update(revision: fixture.model.presentationRevision, selection: [member.id])
			let row = try #require(fixture.controller.row(for: member.id))
			#expect(table.selectedRowIndexes == IndexSet(integer: row))
			#expect(abs(clip.bounds.minY - table.rect(ofRow: row).minY - 7) < 0.5)
			#expect(fixture.model.memberShowingProfile == member.id)
		}
	}

	@Test("The table's container names the list and carries its member count through joins and parts")
	func containerCarriesMemberCount() {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		let container = fixture.controller.scrollView
		#expect(container.accessibilityLabel() == String(localized: .MemberList.sectionMembers))
		#expect(container.accessibilityIdentifier() == AccessibilityIdentifier.memberCount)
		#expect(container.accessibilityValue() as? String == "3")
		#expect(fixture.controller.tableView.isDescendant(of: container))

		let joined = (0 ..< 500).map { Member(user: User(nickname: "joined\($0)")) }
		fixture.model.membersDidChange(fixture.members + joined)
		fixture.controller.update(revision: fixture.model.presentationRevision, selection: [])
		#expect(container.accessibilityValue() as? String == "503")

		fixture.model.membersDidChange(Array(fixture.members.prefix(1)))
		fixture.controller.update(revision: fixture.model.presentationRevision, selection: [])
		#expect(container.accessibilityValue() as? String == "1")
	}

	@Test("Rank headings scroll with their members instead of gaining a floating background and separator")
	func rankHeadingsDoNotFloat() throws {
		var members = (0 ..< 80).map { Member(user: User(nickname: "member\($0)")) }
		for index in 0 ..< 40 {
			members[index].modes = "o"
		}
		let fixture = Fixture(members: members)
		defer { fixture.window.close() }
		fixture.window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
		fixture.window.order(.below, relativeTo: 0)
		let table = fixture.controller.tableView
		#expect(table.floatsGroupRows == false)
		for headingIndex in [0, 41] {
			let heading = try #require(table.rowView(atRow: headingIndex, makeIfNecessary: true))
			#expect(heading.isGroupRowStyle)
			let clip = fixture.controller.scrollView.contentView
			clip.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: headingIndex + 2).minY))
			fixture.controller.scrollView.reflectScrolledClipView(clip)
			table.layoutSubtreeIfNeeded()
			fixture.window.displayIfNeeded()
			#expect(table.rect(ofRow: headingIndex).maxY < table.visibleRect.minY)
			if let displayedHeading = table.rowView(atRow: headingIndex, makeIfNecessary: false) {
				#expect(displayedHeading.isFloating == false)
				#expect(displayedHeading.convert(displayedHeading.bounds, to: table).maxY < table.visibleRect.minY)
			}
		}
	}

	@Test("Keyboard and accessibility menus target the selected row")
	func selectionContextMenuUsesSelectedMember() throws {
		let fixture = Fixture(count: 3)
		defer { fixture.window.close() }
		let table = fixture.controller.tableView
		#expect(table.selectionContextMenu() == nil)
		table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
		let menu = try #require(table.selectionContextMenu())
		#expect(menu.items.first?.representedObject as? User.ID == fixture.members[2].id)
		#expect(fixture.model.selectedMemberIDs == [fixture.members[2].id])
		#expect(fixture.model.memberShowingProfile == nil)
	}

	private struct Fixture {
		let model: MemberList
		let controller: MemberListTableController
		let window: NSWindow
		let members: [Member]

		init(count: Int) {
			self.init(members: (0 ..< count).map { Member(user: User(nickname: "member\($0)")) })
		}

		init(members: [Member]) {
			self.members = members
			model = MemberList()
			model.membersDidChange(members)
			controller = MemberListTableController(model: model)
			window = NSWindow(
				contentRect: NSRect(x: 0, y: 0, width: 240, height: 320),
				styleMask: .borderless, backing: .buffered, defer: false
			)
			window.isReleasedWhenClosed = false
			window.contentView = controller.scrollView
			controller.update(revision: model.presentationRevision, selection: [])
			window.contentView?.layoutSubtreeIfNeeded()
		}

		func assign(to conversation: Conversation) {
			model.assign(to: conversation)
			controller.update(revision: model.presentationRevision, selection: model.selectedMemberIDs)
			window.contentView?.layoutSubtreeIfNeeded()
		}

		func presentOffscreen() {
			window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
			window.order(.below, relativeTo: 0)
			controller.tableView.layoutSubtreeIfNeeded()
			window.displayIfNeeded()
		}

		func point(on row: Int) -> NSPoint {
			let rect = controller.tableView.rect(ofRow: row)
			return NSPoint(x: rect.midX, y: rect.midY)
		}
	}

	private func makeConversation(named name: String, count: Int, session: TestServerSession) -> Conversation {
		let conversation = Conversation(config: ConversationConfig(name: name))
		conversation.associatedSession = session
		conversation.activate()
		conversation.withMemberPresentationUpdates {
			for index in 0 ..< count {
				conversation.addMember(Member(user: User(nickname: "\(name.dropFirst())-\(index)"), prefixes: session.currentUserPrefixes))
			}
		}
		return conversation
	}
}
