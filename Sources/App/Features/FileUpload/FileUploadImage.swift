// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image about to be uploaded: whether it tells where it was made, the same
/// image without that, and a small picture of it.
nonisolated struct FileUploadImage {
	/// The longest side of the picture in the sheet, in pixels.
	private static let thumbnailSize = 128
	/// The largest image drawn at all, in pixels.
	private static let maximumPixelCount = 200_000_000
	/// The largest file rewritten in memory to take the location out.
	private static let maximumRewrittenSize = 256 << 20

	private let source: CGImageSource

	/// `nil` for a file that is not an image this Mac can read.
	init?(contentsOf url: URL) {
		guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
		self.init(data: data)
	}

	private init?(data: Data) {
		guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
		      CGImageSourceGetType(source) != nil, CGImageSourceGetCount(source) > 0
		else { return nil }
		self.source = source
		size = data.count
	}

	private let size: Int

	/// Whether any picture in the file says where it was taken.
	var holdsLocation: Bool {
		(0 ..< CGImageSourceGetCount(source)).contains { index in
			if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] {
				let location = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any]
				let caption = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
				if location?.isEmpty == false || caption?.keys.contains(where: { Self.placeProperties.contains($0 as String) }) == true {
					return true
				}
			}
			return CGImageSourceCopyMetadataAtIndex(source, index, nil).map(Self.locationTags)?.isEmpty == false
		}
	}

	/** The file with its location taken out and its pictures as they were, or
	 nil when that cannot be done to a file of its kind.

	 The rest of the metadata is written back, because the orientation is part
	 of it. The result is read again, so what cannot be taken out is noticed. */
	func withoutLocation() -> Data? {
		guard size <= Self.maximumRewrittenSize, let type = CGImageSourceGetType(source) else { return nil }
		/* Copied, a PNG keeps its location and a TIFF keeps the old bytes beside
		 the new ones. Neither loses anything by being written again, except
		 when it moves or has several pages. */
		if [UTType.png, .tiff].map(\.identifier).contains(type as String) {
			guard CGImageSourceGetCount(source) == 1, isDrawable else { return nil }
			return rewritten(as: type, by: writeWithoutLocation)
		}
		return rewritten(as: type, by: copyWithoutLocation)
	}

	/// What `write` makes of the file, if it left no location and every picture.
	private func rewritten(as type: CFString, by write: (CGImageDestination) -> Bool) -> Data? {
		let count = CGImageSourceGetCount(source)
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(output, type, count, nil), write(destination),
		      let result = Self(data: output as Data), result.holdsLocation == false,
		      CGImageSourceGetCount(result.source) == count, CGImageSourceGetType(result.source) == type
		else { return nil }
		return output as Data
	}

	/// Copies the pictures as they are encoded, with the other metadata.
	private func copyWithoutLocation(to destination: CGImageDestination) -> Bool {
		guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap(CGImageMetadataCreateMutableCopy)
		else { return false }
		for path in Self.locationTags(in: metadata) {
			CGImageMetadataRemoveTagWithPath(metadata, nil, path as CFString)
		}
		return CGImageDestinationCopyImageSource(destination, source, [
			kCGImageDestinationMetadata: metadata,
			kCGImageDestinationMergeMetadata: false,
		] as CFDictionary, nil)
	}

	/// Writes the picture again with its orientation, resolution and the like,
	/// and without the fields that tell a place.
	private func writeWithoutLocation(to destination: CGImageDestination) -> Bool {
		guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
		      var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
		else { return false }
		properties[kCGImagePropertyGPSDictionary] = nil
		if let caption = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
			properties[kCGImagePropertyIPTCDictionary] = caption.filter { !Self.placeProperties.contains($0.key as String) }
		}
		CGImageDestinationAddImage(destination, image, properties as CFDictionary)
		return CGImageDestinationFinalize(destination)
	}

	/// The older caption fields that name a place in words.
	private static let placeProperties = Set([
		kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
		kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName,
		kCGImagePropertyIPTCContentLocationCode, kCGImagePropertyIPTCContentLocationName,
	].map { $0 as String })

	/// The newer tags that name one.
	private static let placeTags: Set<String> = [
		"photoshop:City", "photoshop:State", "photoshop:Country",
		"Iptc4xmpCore:Location", "Iptc4xmpCore:CountryCode",
		"Iptc4xmpExt:LocationCreated", "Iptc4xmpExt:LocationShown",
	]

	private static func locationTags(in metadata: CGImageMetadata) -> [String] {
		var paths: [String] = []
		CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
			let path = path as String
			if path.contains("GPS") || placeTags.contains(path) {
				paths.append(path)
			}
			return true
		}
		return paths
	}

	/// The first picture, small, as a PNG.
	func thumbnail() -> Data? {
		guard isDrawable, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailSize,
		] as CFDictionary) else { return nil }
		return Self.encode(image)
	}

	/// Pasted image data as a PNG. A PNG stays as it is.
	static func png(from data: Data) -> Data? {
		guard let image = Self(data: data) else { return nil }
		if CGImageSourceGetType(image.source) as String? == UTType.png.identifier {
			return data
		}
		guard image.isDrawable, let picture = CGImageSourceCreateImageAtIndex(image.source, 0, nil) else { return nil }
		return encode(picture)
	}

	private var isDrawable: Bool {
		guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
		      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
		      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
		else { return false }
		let (count, overflows) = width.multipliedReportingOverflow(by: height)
		return overflows == false && count > 0 && count <= Self.maximumPixelCount
	}

	private static func encode(_ image: CGImage) -> Data? {
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
		else { return nil }
		CGImageDestinationAddImage(destination, image, nil)
		return CGImageDestinationFinalize(destination) ? output as Data : nil
	}
}
