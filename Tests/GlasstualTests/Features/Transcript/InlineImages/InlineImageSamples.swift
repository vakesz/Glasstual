// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// Image files made for the inline image tests.
enum InlineImageSamples {
	static func stillImage(width: Int, height: Int, orientation: Int = 1) throws -> Data {
		let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
		let context = try #require(CGContext(
			data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		))
		try context.setFillColor(#require(CGColor(colorSpace: space, components: [0.9, 0.2, 0.1, 1])))
		context.fill(CGRect(x: 0, y: 0, width: width, height: height))
		let image = try #require(context.makeImage())
		let data = NSMutableData()
		let destination = try #require(CGImageDestinationCreateWithData(
			data,
			UTType.jpeg.identifier as CFString,
			1,
			nil
		))
		CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
		try #require(CGImageDestinationFinalize(destination))
		return data as Data
	}

	static func gif(frames: Int) -> Data {
		var data = Data("GIF89a".utf8)
		data.append(contentsOf: [1, 0, 1, 0, 0x80, 0, 0, 255, 0, 0, 0, 255, 0])
		data.append(contentsOf: [0x21, 0xFF, 11])
		data.append(Data("NETSCAPE2.0".utf8))
		data.append(contentsOf: [3, 1, 3, 0, 0])
		for index in 0 ..< frames {
			data.append(contentsOf: [0x21, 0xF9, 4, index.isMultiple(of: 2) ? 0x09 : 0x0D, index == 0 ? 2 : 7, 0, 0, 0])
			data.append(contentsOf: [
				0x2C,
				0,
				0,
				0,
				0,
				1,
				0,
				1,
				0,
				0,
				2,
				2,
				index.isMultiple(of: 2) ? 0x44 : 0x4C,
				1,
				0,
			])
		}
		data.append(0x3B)
		return data
	}
}
