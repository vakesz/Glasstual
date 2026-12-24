// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct InlineImageLimits: Sendable {
	var maximumEncodedBytes = 16 * 1024 * 1024
	var maximumDimension = 16384
	var maximumPixels = 16 * 1024 * 1024
	var maximumFrames = 120
	var maximumDecodedBytes = 64 * 1024 * 1024
	var thumbnailDimension = 1024

	var workingByteCount: Int? {
		guard maximumEncodedBytes > 0, maximumDimension > 0, maximumPixels > 0,
		      maximumFrames > 0, maximumDecodedBytes > 0, thumbnailDimension > 0,
		      thumbnailDimension <= maximumDimension,
		      let encoded = Self.product(maximumEncodedBytes, 3),
		      let decoded = Self.product(maximumDecodedBytes, 2)
		else { return nil }
		let total = encoded.addingReportingOverflow(decoded)
		return total.overflow ? nil : total.partialValue
	}

	static func product(_ lhs: Int, _ rhs: Int) -> Int? {
		guard lhs >= 0, rhs >= 0 else { return nil }
		let result = lhs.multipliedReportingOverflow(by: rhs)
		return result.overflow ? nil : result.partialValue
	}

	/// How many pixels a canvas has, refused past the dimension and pixel limits.
	func pixelCount(width: Int, height: Int) throws -> Int {
		guard width > 0, height > 0, width <= maximumDimension, height <= maximumDimension,
		      let pixels = Self.product(width, height), pixels <= maximumPixels
		else { throw InlineImageError.resourceLimit }
		return pixels
	}

	/// The memory a decoded image takes, row padding included. Unless told
	/// otherwise it allows for 128-bit pixels.
	func footprint(width: Int, height: Int, bytesPerPixel: Int = 16) throws -> Int {
		_ = try pixelCount(width: width, height: height)
		guard let row = Self.product(width, bytesPerPixel), row <= Int.max - 256,
		      let bytes = Self.product(row + 256, height), bytes <= maximumDecodedBytes
		else { throw InlineImageError.resourceLimit }
		return bytes
	}

	/** Refuses a still image whose source could not be held while it is scaled.

	 A preview is scaled down from the source, and for some formats, PNG among
	 them, ImageIO decodes the whole source first. ``workingByteCount`` reserves
	 twice ``maximumDecodedBytes`` for that: 16 Mi pixels at 4 bytes each is 64
	 MiB and fits. Samples deeper than 8 bits take 8 bytes a pixel. */
	func checkStillSource(width: Int, height: Int, depth: Int) throws {
		let pixels = try pixelCount(width: width, height: height)
		guard let bytes = Self.product(pixels, depth > 8 ? 8 : 4),
		      let reservation = Self.product(maximumDecodedBytes, 2), bytes <= reservation
		else { throw InlineImageError.resourceLimit }
	}
}

nonisolated enum InlineImageDecoder {
	struct Preview: Sendable {
		let data: Data
		let residentByteCount: Int
	}

	@concurrent
	static func prepare(_ data: Data, limits: InlineImageLimits) async throws -> Preview {
		try Task.checkCancellation()
		guard limits.workingByteCount != nil, !data.isEmpty, data.count <= limits.maximumEncodedBytes else {
			throw InlineImageError.resourceLimit
		}
		return try autoreleasepool {
			let options = [kCGImageSourceShouldCache: false] as CFDictionary
			guard let source = CGImageSourceCreateWithData(data as CFData, options),
			      CGImageSourceGetStatus(source) == .statusComplete,
			      let type = CGImageSourceGetType(source) as String?,
			      [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier,
			       UTType.tiff.identifier, UTType.heic.identifier, UTType.heif.identifier,
			       UTType.webP.identifier].contains(type)
			else { throw InlineImageError.unsupportedContent }
			let count = CGImageSourceGetCount(source)
			guard count > 0, count <= limits.maximumFrames else { throw InlineImageError.resourceLimit }
			guard type != UTType.gif.identifier || data.last == 0x3B else {
				throw InlineImageError.unsupportedContent
			}
			let animated = count > 1
			guard !animated || type == UTType.gif.identifier || type == UTType.png.identifier else {
				throw InlineImageError.unsupportedContent
			}
			var aggregate = 0
			var canvasWidth = 0
			var canvasHeight = 0
			if let properties = CGImageSourceCopyProperties(source, options) as? [CFString: Any] {
				canvasWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
				canvasHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
			}
			// Probe every frame before asking any codec to allocate pixel storage.
			for index in 0 ..< count {
				try Task.checkCancellation()
				guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, options) as? [CFString: Any],
				      let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
				      let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
				      let depth = properties[kCGImagePropertyDepth] as? NSNumber,
				      depth.intValue > 0, depth.intValue <= 16
				else { throw InlineImageError.unsupportedContent }
				let fullWidth = max(canvasWidth, width.intValue)
				let fullHeight = max(canvasHeight, height.intValue)
				guard animated else {
					try limits.checkStillSource(width: fullWidth, height: fullHeight, depth: depth.intValue)
					continue
				}
				let footprint = try limits.footprint(
					width: fullWidth, height: fullHeight, bytesPerPixel: depth.intValue > 8 ? 16 : 4
				)
				guard footprint <= limits.maximumDecodedBytes - aggregate
				else { throw InlineImageError.resourceLimit }
				aggregate += footprint
			}
			if animated {
				for index in 0 ..< count {
					try Task.checkCancellation()
					try autoreleasepool {
						guard let image = CGImageSourceCreateImageAtIndex(source, index, [
							kCGImageSourceShouldCache: true,
							kCGImageSourceShouldCacheImmediately: true,
						] as CFDictionary) else { throw InlineImageError.unsupportedContent }
						try validate(image, limits: limits)
					}
					CGImageSourceRemoveCacheAtIndex(source, index)
				}
				try Task.checkCancellation()
				// Byte preservation also preserves disposal, blend operations, loop counts,
				// unclamped delays and colour profiles. Never transcode to a still frame.
				return Preview(data: data, residentByteCount: data.count + aggregate)
			}
			guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
				kCGImageSourceCreateThumbnailFromImageAlways: true,
				kCGImageSourceCreateThumbnailWithTransform: true,
				kCGImageSourceThumbnailMaxPixelSize: limits.thumbnailDimension,
				kCGImageSourceShouldCacheImmediately: true,
			] as CFDictionary) else { throw InlineImageError.unsupportedContent }
			try validate(image, limits: limits)
			try Task.checkCancellation()
			let output = try encode(image, maximumBytes: limits.maximumEncodedBytes)
			try Task.checkCancellation()
			let footprint = try limits.footprint(width: image.width, height: image.height)
			return Preview(data: output, residentByteCount: output.count + footprint)
		}
	}

	/** Writes the thumbnail as PNG and refuses one that came out larger than the
	 encoded limit.

	 The image is already bounded to ``InlineImageLimits/thumbnailDimension`` and
	 its pixel footprint is checked before it is drawn, so the output is bounded
	 too; the length check is what turns that into a guarantee. */
	private static func encode(_ image: CGImage, maximumBytes: Int) throws -> Data {
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(
			output, UTType.png.identifier as CFString, 1, nil
		) else { throw InlineImageError.unsupportedContent }
		// The transform bakes EXIF orientation into pixels. ImageIO embeds the
		// resulting CGImage colour space instead of dropping its profile.
		CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 1] as CFDictionary)
		guard CGImageDestinationFinalize(destination) else { throw InlineImageError.unsupportedContent }
		guard output.length <= maximumBytes else { throw InlineImageError.resourceLimit }
		return output as Data
	}

	private static func validate(_ image: CGImage, limits: InlineImageLimits) throws {
		_ = try limits.pixelCount(width: image.width, height: image.height)
		guard let bytes = InlineImageLimits.product(image.bytesPerRow, image.height),
		      bytes <= limits.maximumDecodedBytes, image.bitsPerPixel <= 128
		else { throw InlineImageError.resourceLimit }
	}
}
