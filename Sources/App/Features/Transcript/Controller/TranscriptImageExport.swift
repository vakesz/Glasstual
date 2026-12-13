// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

enum TranscriptImageExport {
	enum Failure: LocalizedError {
		case encoding
		var errorDescription: String? {
			String(localized: .Transcript.imageEncodingFailed)
		}
	}

	static func pngData(from image: NSImage) throws -> Data {
		guard let representation = image.tiffRepresentation,
		      let bitmap = NSBitmapImageRep(data: representation),
		      let data = bitmap.representation(using: .png, properties: [:])
		else { throw Failure.encoding }
		return data
	}

	@concurrent
	static func write(_ data: Data, to url: URL) async throws {
		try data.write(to: url, options: .atomic)
	}
}
