// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import ImageIO
import Testing
import UniformTypeIdentifiers

/// What an image's bytes become before they are shown.
@Suite("Inline image decoding", .serialized)
@MainActor
struct InlineImageDecodingTests {
	@Test("Static decoding downsamples, applies orientation and preserves the colour profile")
	func orientedStaticPreview() async throws {
		let data = try InlineImageSamples.stillImage(width: 80, height: 40, orientation: 6)
		var limits = InlineImageLimits()
		limits.thumbnailDimension = 32
		let preview = try await InlineImageDecoder.prepare(data, limits: limits)
		let source = try #require(CGImageSourceCreateWithData(preview.data as CFData, nil))
		let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
		#expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
		#expect(image.width == 16)
		#expect(image.height == 32)
		#expect(image.colorSpace?.name == CGColorSpace.displayP3)
		#expect(preview.residentByteCount >= image.bytesPerRow * image.height + preview.data.count)
	}

	@Test("GIF bytes preserve unequal delays, looping, transparency and restore disposal")
	func animationIsNotFlattened() async throws {
		let data = InlineImageSamples.gif(frames: 2)
		let expectedRepeatCount: UInt16 = 3
		let expectedPlayCount = 4
		// The fixture's NETSCAPE2.0 field stores repeats after the initial play,
		// unlike APNG's num_plays. ImageIO reports the total number of plays.
		let extensionRange = try #require(data.range(of: Data("NETSCAPE2.0".utf8)))
		let repeatOffset = extensionRange.upperBound + 2 // Sub-block length and identifier.
		#expect(UInt16(data[repeatOffset]) | UInt16(data[repeatOffset + 1]) << 8 == expectedRepeatCount)
		let inputSource = try #require(CGImageSourceCreateWithData(data as CFData, nil))
		let inputProperties = try #require(CGImageSourceCopyProperties(inputSource, nil) as? [CFString: Any])
		let inputGIF = try #require(inputProperties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
		let inputPlayCount = try #require((inputGIF[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue)
		#expect(inputPlayCount == expectedPlayCount)
		let preview = try await InlineImageDecoder.prepare(data, limits: .init())
		#expect(preview.data == data)
		let decodedSource = try #require(CGImageSourceCreateWithData(preview.data as CFData, nil))
		#expect(CGImageSourceGetCount(decodedSource) == 2)
		let properties = try #require(CGImageSourceCopyProperties(decodedSource, nil) as? [CFString: Any])
		let gif = try #require(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
		#expect((gif[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue == inputPlayCount)
		for index in 0 ..< 2 {
			let frame = try #require(CGImageSourceCopyPropertiesAtIndex(decodedSource, index, nil) as? [CFString: Any])
			let timing = try #require(frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])
			#expect((timing[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?
				.doubleValue == (index == 0 ? 0.02 : 0.07))
		}
	}

	@Test("A one-frame GIF follows the bounded static-image path")
	func singleFrameGIFBecomesAStaticPreview() async throws {
		let data = InlineImageSamples.gif(frames: 1)
		let preview = try await InlineImageDecoder.prepare(data, limits: .init())
		let source = try #require(CGImageSourceCreateWithData(preview.data as CFData, nil))
		#expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
		#expect(CGImageSourceGetCount(source) == 1)
	}

	@Test("APNG preserves its original animation controls")
	func animatedPNG() async throws {
		let still = try InlineImageSamples.stillImage(width: 8, height: 8)
		let source = try #require(CGImageSourceCreateWithData(still as CFData, nil))
		let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
		let data = NSMutableData()
		let destination = try #require(CGImageDestinationCreateWithData(
			data,
			UTType.png.identifier as CFString,
			2,
			nil
		))
		CGImageDestinationSetProperties(destination, [
			kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 4],
		] as CFDictionary)
		for delay in [0.04, 0.17] {
			CGImageDestinationAddImage(destination, image, [
				kCGImagePropertyPNGDictionary: [
					kCGImagePropertyAPNGUnclampedDelayTime: delay,
					kCGImagePropertyAPNGDelayTime: delay,
				],
			] as CFDictionary)
		}
		try #require(CGImageDestinationFinalize(destination))
		let preview = try await InlineImageDecoder.prepare(data as Data, limits: .init())
		#expect(preview.data == data as Data)
		let animatedSource = try #require(CGImageSourceCreateWithData(preview.data as CFData, nil))
		#expect(CGImageSourceGetCount(animatedSource) == 2)
	}

	@Test("Enormous compressed canvases and excess frames reject before pixel decoding")
	func compressedBombs() async throws {
		var enormous = InlineImageSamples.gif(frames: 1)
		enormous.replaceSubrange(6 ..< 10, with: [255, 255, 255, 255])
		await #expect(throws: InlineImageError.self) {
			try await InlineImageDecoder.prepare(enormous, limits: .init())
		}
		await #expect(throws: InlineImageError.self) {
			try await InlineImageDecoder.prepare(InlineImageSamples.gif(frames: 121), limits: .init())
		}
		var limits = InlineImageLimits()
		limits.maximumDecodedBytes = 400 // Each frame fits, but two full canvases do not.
		await #expect(throws: InlineImageError.self) {
			try await InlineImageDecoder.prepare(InlineImageSamples.gif(frames: 2), limits: limits)
		}
		let compressed = try InlineImageSamples.stillImage(width: 1024, height: 1024)
		#expect(compressed.count < 128 * 1024)
		limits.maximumDecodedBytes = 1024 * 1024
		await #expect(throws: InlineImageError.self) {
			try await InlineImageDecoder.prepare(compressed, limits: limits)
		}
	}

	@Test("Dimension, pixel, stride and reservation arithmetic rejects overflow")
	func checkedArithmetic() throws {
		var limits = InlineImageLimits()
		limits.maximumDimension = Int.max
		limits.maximumPixels = Int.max
		limits.maximumDecodedBytes = Int.max
		#expect(throws: InlineImageError.self) { try limits.footprint(width: Int.max, height: Int.max) }
		#expect(throws: InlineImageError.self) { try limits.footprint(width: Int.max / 8, height: 1) }
		#expect(throws: InlineImageError.self) { try limits.footprint(width: 0, height: 1) }
		#expect(limits.workingByteCount == nil)
		#expect(InlineImageLimits.product(Int.max, 2) == nil)
		#expect(InlineImageBudget().request(view: "overflow", bytes: limits.workingByteCount) { _ in } == nil)
	}

	@Test("Malformed, truncated and non-image bodies never become previews")
	func invalidBodies() async {
		for data in [Data(), Data("<svg/>".utf8), InlineImageSamples.gif(frames: 2).dropLast(8)] {
			await #expect(throws: InlineImageError.self) {
				try await InlineImageDecoder.prepare(data, limits: .init())
			}
		}
	}

	@Test("A PNG transcode cannot grow past the output byte cap")
	func boundedEncodedOutput() async throws {
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(
			data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512,
			space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
		))
		let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
		var random: UInt32 = 1
		for index in 0 ..< 65536 {
			random = random &* 1_664_525 &+ 1_013_904_223
			pixels[index] = UInt8(truncatingIfNeeded: random >> 24)
		}
		let image = try #require(context.makeImage())
		let data = NSMutableData()
		let destination = try #require(CGImageDestinationCreateWithData(
			data,
			UTType.jpeg.identifier as CFString,
			1,
			nil
		))
		CGImageDestinationAddImage(
			destination,
			image,
			[kCGImageDestinationLossyCompressionQuality: 0.05] as CFDictionary
		)
		try #require(CGImageDestinationFinalize(destination))
		var limits = InlineImageLimits()
		limits.maximumEncodedBytes = data.length
		await #expect(throws: InlineImageError.self) {
			try await InlineImageDecoder.prepare(data as Data, limits: limits)
		}
	}
}
