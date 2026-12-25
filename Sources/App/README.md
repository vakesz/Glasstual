# Application code

Group code by the feature or domain that owns its state. Keep each feature's
views, models, strings and platform adapters together.

## Ownership

| Directory | Owns |
| --- | --- |
| `Application` | Lifecycle, scenes, menus, alerts, URL handling, Shortcuts intents, Focus filter and service composition. |
| `Chat` | Sessions, conversations, inbound handling, outbound delivery, connection negotiation, history, address book, notifications, local commands, logging, DCC, network catalog, bouncer networks and the localized text of protocol values. |
| `SettingsKeys` | Typed settings and what each declares: storage, validation, the pane and title that show it, reload requests and import risk. Registration and repair, and access to the chosen transcript folder. |
| `Features` | User-facing features and their presentation state. |
| `Controls` | Shared controls, keyboard dispatch, text editing, layout metrics and color math. |
| `Localization` | Shared catalogs, typed accessors and text formatting. |
| `Platform` | What every other directory may use: log identifiers, property-list values, application paths, info and group, bundle resources, launch mode and system handoff, notification messages and subscriptions, link scheme rules, public addresses, the proxy route of web requests, private files, signposts and accessibility identifiers. |
| `Resources` | App icon, documents and runtime property lists. |

## Dependencies

- `Platform` depends on no other application directory.
- `Application` composes features, chat, protocol and shared controls.
- Features use chat and protocol models, typed settings and shared controls.
- `Chat` uses `IRCProtocol`. Protocol grammar and values do not depend on chat
  sessions, conversations or settings. Session-owned handling belongs in
  `Chat/Inbound`, `Chat/Outbound` and `Chat/Connection`. Neither layer names
  concrete types from `Features`.
- `IRCProtocol` has no user-facing text, settings or AppKit. `Chat` adds those
  in extensions of its types.
- `SettingsKeys` declares keys that hold the persisted value types of the area
  that owns them, such as `TranscriptTheme`, `MessageRule`, `IdleAwayDecision`
  and `ChatSettings`.
- Domain code requests UI work through `Chat/Ports`, supplied by `ChatServices`.
  Use a closure for one operation and a protocol for related operations.
- `Controls` has no feature dependencies or feature state.
- `SettingsReload` publishes requests. Each feature handles its own updates.
- App-wide service composition belongs in `Application/AppServices.swift`. The
  application delegate owns the one `AppServices`, and only `Application` names
  the type. Whatever reads settings, the keychain or the disk is lazy there,
  because the object exists before the default settings are registered.
- A feature takes the objects it uses through its initializer: one or two as
  parameters, three or more as a struct named for the consumer, such as
  `MainWindowDependencies`. Do not pass a struct on to a part that uses one
  member of it.
- Only two callers the system creates look the services up through
  `NSApp.delegate`: `MainWindow.restoreWindow`, and the App Intents and Focus
  filter through `IntentCatalog.actions()`.
- `Sources/Shared` contains only XPC contract declarations compiled by both
  the app and the IRC connection host.
- `Sources/ConnectionCore` is a static library of connection rules and codecs
  for both processes: peer admission, flood control, disconnect reasons, line
  and WebSocket framing, certificate evaluation and the TLS policy vendored in
  `Sources/CocoaExtensions/SecureTransport`.
- `Sources/IRCProtocol` is a static library the app links, holding IRC wire
  parsing, command vocabulary, capability definitions, mode grammar, formatting
  codes, ISO 8601 timestamps, outbound limits and transport-security policies.
- `Sources/ConnectionHost` is the XPC service that owns the IRC sockets. It
  links `ConnectionCore` and not `CocoaExtensions`, and has a keychain group of
  its own and none of the app's.

## Notable owners

- `Chat/Bouncer`: soju network discovery, one connection per network, the
  sidebar hierarchy, and ZNC commands, playback and module messages.
- `Chat/DirectConnection`: DCC file transfers, direct chats, their encryption
  and XDCC requests. `FileTransfer` holds every transfer and its negotiation;
  only `DCCFileTransferRegistry` decides which transfer a peer's request is
  about.
- `Features/FileTransfer`: the File Transfers window, download destinations and
  disk space, and the text of a transfer's phases and failures.
- `Features/FileUpload`: uploads to the file host a server names: the private
  copies, the sheet that asks, the transfer and its rows, and the offer to upload
  a long paste.
- `Chat/Formatting`: the colors, fonts and control codes of text a person is
  composing.
- `Chat/Session/Config`: persisted server and conversation configuration.
  `Chat/Session/Keychain` stores its secrets.
- `Application/Intents`: Shortcuts actions and entities.
- `Application/FocusFilter`: the Focus filter intent.
- `Features/NetworkPicker`: the bundled network list that onboarding and the
  connection sheet share.
- `Features/ScrollbackSearch`: search across stored history and its window.
- `Features/Mentions`: the saved list of messages that mentioned the reader, its
  file and its window. `Chat/Ports/MentionRecording` is how the chat code adds
  to it and takes from it.
- `Features/TranscriptLogViewer`: browsing transcript log files.
- `Features/InlinePrompts`: questions waiting for an answer, their cards in the
  conversation and the commands that answer them.
- `Features/Scripts`: script discovery, execution, installation prompts and
  strings.
- `Features/SettingsTransfer`: settings export, import preview and commit, and
  recovery backups.
- `Features/Transcript`: `Controller` owns line delivery, history loading,
  reactions and redactions; `Rendering` turns lines into semantic
  `TranscriptRow` values; `View` holds the TextKit adapter; `InlineImages` owns
  bounded image fetching and decoding; `Theme` owns the transcript theme, its
  presets and its storage.

## UI

SwiftUI owns layout, navigation, forms, sheets and scenes. The AppKit adapters
listed in [AGENTS.md](../../AGENTS.md) provide native capabilities and list
rendering. Feature models own domain state.

The main window uses a navigation sidebar and a native member-list inspector.
SwiftUI provides the inspector's resize interaction. A typed window setting
stores its width for later presentations and launches.

## Files

- Name a file after its primary type or concern.
- Keep a small type beside its sole collaborator. Give it a separate file
  when it has multiple callers or hides an independently changing concern.
- Aim for files under 500 lines. Split by responsibility, not line count.
- Keep a sheet's model, session and view together until roughly 250 lines,
  then move the view to `<Name>View.swift`.
- Add a subdirectory only for a cohesive subsystem.
- Prefer domain names. Avoid `Support`, `Utilities`, `Helpers`, `Misc`,
  `Policies`, `Types` and `Models` as catch-all filenames.
- Keep feature String Catalogs beside their consumers.
- Keep abstractions that own behavior. Remove wrappers that only rename a call.

Run `make generate` after adding, moving or removing files.
