// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("List row metrics")
struct ListRowMetricsTests {
	@Test("A table's own default size and a custom height read as medium")
	func defaultIsMedium() {
		#expect(ListRowMetrics.Size(NSTableView.RowSizeStyle.default) == .medium)
		#expect(ListRowMetrics.Size(NSTableView.RowSizeStyle.custom) == .medium)
		#expect(ListRowMetrics.Size(NSTableView.RowSizeStyle.small) == .small)
		#expect(ListRowMetrics.Size(NSTableView.RowSizeStyle.large) == .large)
	}

	@Test("A two-line row fits both lines and is never shorter than a one-line row")
	func twoLineRow() {
		for style in [ListRowMetrics.Size.small, .medium, .large] {
			let metrics = ListRowMetrics(style)
			let title = TextLineMetrics.lineHeight(for: .systemFont(ofSize: metrics.textPointSize))
			let subtitle = TextLineMetrics.lineHeight(for: .systemFont(ofSize: metrics.secondaryPointSize))
			let height = metrics.twoLineRowHeight(oneLineRowHeight: 24)
			#expect(height >= title + subtitle)
			#expect(height >= 24)
			#expect(metrics.twoLineRowHeight(oneLineRowHeight: 80) == 80)
		}
	}
}
