// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import ImageIO
import Testing
import UniformTypeIdentifiers

/// Which image sizes get a preview.
@Suite("Inline image decoder sizes", .timeLimit(.minutes(1)))
struct InlineImageDecoderTests {
	@Test("A camera photo and a 4K screenshot are scaled down to a preview", arguments: [
		(4032, 3024, UTType.jpeg), (3840, 2160, UTType.png),
	])
	func largeStillsArePreviewed(width: Int, height: Int, type: UTType) async throws {
		let data = try Self.image(width: width, height: height, type: type)

		let preview = try await InlineImageDecoder.prepare(data, limits: .init())

		let source = try #require(CGImageSourceCreateWithData(preview.data as CFData, nil))
		let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
		#expect(max(image.width, image.height) == 1024)
	}

	@Test("An avatar at the largest size its limits name is accepted")
	func largestAvatarIsAccepted() async throws {
		let data = try Self.image(width: 1024, height: 1024, type: .png)
		let limits = RemoteImageStore.Configuration.avatars.limits

		await #expect(throws: Never.self) {
			try await InlineImageDecoder.prepare(data, limits: limits)
		}
	}

	@Test("A still past the source pixel limit is refused")
	func tooManyPixels() async throws {
		let data = try Self.image(width: 4097, height: 4096, type: .png)

		await #expect(throws: InlineImageError.resourceLimit) {
			try await InlineImageDecoder.prepare(data, limits: .init())
		}
	}

	@Test("A source is held against the memory it takes at its own depth")
	func sourceDepthCounts() throws {
		var limits = InlineImageLimits()
		limits.maximumDecodedBytes = 2 * 1024 * 1024

		#expect(throws: Never.self) { try limits.checkStillSource(width: 1024, height: 1024, depth: 8) }
		#expect(throws: InlineImageError.resourceLimit) {
			try limits.checkStillSource(width: 1024, height: 1024, depth: 16)
		}
	}

	@Test("An ordinary animation is accepted, and one whose frames add up past the limit is refused")
	func animationsAreHeldToTheirTotal() async throws {
		let ordinary = try Self.image(width: 480, height: 270, type: .gif, frames: 40)
		let oversized = try Self.image(width: 1000, height: 1000, type: .gif, frames: 20)

		let preview = try await InlineImageDecoder.prepare(ordinary, limits: .init())
		#expect(preview.data == ordinary)
		await #expect(throws: InlineImageError.resourceLimit) {
			try await InlineImageDecoder.prepare(oversized, limits: .init())
		}
	}

	private static func image(width: Int, height: Int, type: UTType, frames: Int = 1) throws -> Data {
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(
			data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
		))
		let data = NSMutableData()
		let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil))
		for frame in 0 ..< frames {
			let shade = CGFloat(frame + 1) / CGFloat(frames + 1)
			try context.setFillColor(#require(CGColor(colorSpace: space, components: [shade, 0.2, 0.1, 1])))
			context.fill(CGRect(x: 0, y: 0, width: width, height: height))
			try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
		}
		try #require(CGImageDestinationFinalize(destination))
		return data as Data
	}
}
