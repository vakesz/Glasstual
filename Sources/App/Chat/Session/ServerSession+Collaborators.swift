// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// The host roles the session fills without any code of their own. A role that
/// needs some is in a `ServerSession+<Role>Host.swift` beside its collaborator.
extension ServerSession: ReadMarkerHost {}
