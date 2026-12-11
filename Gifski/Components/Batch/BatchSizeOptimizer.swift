import Foundation
import AVFoundation

struct BatchDimensionBounds: Sendable, Hashable {
	var maxWidth: Int?
	var maxHeight: Int?

	func boundedDimensions(
		sourceWidth: Int,
		sourceHeight: Int,
		scaleFraction: Double = 1.0
	) -> (width: Int, height: Int) {
		let safeSourceWidth = max(4, sourceWidth)
		let safeSourceHeight = max(4, sourceHeight)

		var baseScale = 1.0
		if let maxWidth, maxWidth > 0 {
			baseScale = min(baseScale, Double(maxWidth) / Double(safeSourceWidth))
		}

		if let maxHeight, maxHeight > 0 {
			baseScale = min(baseScale, Double(maxHeight) / Double(safeSourceHeight))
		}

		let scale = baseScale * scaleFraction.clamped(to: 0.05...1.0)
		var width = max(4, Int((Double(safeSourceWidth) * scale).rounded()))
		var height = max(4, Int((Double(safeSourceHeight) * scale).rounded()))

		if let maxWidth, maxWidth > 0, width > maxWidth {
			width = maxWidth
			height = max(4, Int((Double(width) * Double(safeSourceHeight) / Double(safeSourceWidth)).rounded()))
		}

		if let maxHeight, maxHeight > 0, height > maxHeight {
			height = maxHeight
			width = max(4, Int((Double(height) * Double(safeSourceWidth) / Double(safeSourceHeight)).rounded()))
		}

		let minDimension = min(16, safeSourceWidth, safeSourceHeight)
		width = max(minDimension, width - (width % 2))
		height = max(minDimension, height - (height % 2))

		if let maxWidth, maxWidth > 0 {
			width = min(width, maxWidth)
		}

		if let maxHeight, maxHeight > 0 {
			height = min(height, maxHeight)
		}

		return (max(4, width), max(4, height))
	}
}

enum BatchOptimizationPriority: String, CaseIterable, Identifiable, Sendable {
	case framerateAndQuality
	case balanced
	case resolution

	var id: String { rawValue }

	var title: String {
		switch self {
		case .framerateAndQuality:
			"Framerate & Quality"
		case .balanced:
			"Balanced"
		case .resolution:
			"Resolution"
		}
	}

	func summary(limitMB: String) -> String {
		switch self {
		case .framerateAndQuality:
			"Keeps framerate & quality high, scaling resolution first to stay under \(limitMB) MB."
		case .balanced:
			"Balances resolution, framerate, and quality to stay under \(limitMB) MB."
		case .resolution:
			"Keeps resolution larger, reducing framerate & quality first to stay under \(limitMB) MB."
		}
	}
}

struct BatchConversionOptions: Sendable {
	var maxFileSizeMB: Double?
	var optimizationPriority = BatchOptimizationPriority.framerateAndQuality
	var dimensionBounds: BatchDimensionBounds
	var frameRate: Int
	var quality: Double
	var loop: Gifski.Loop
	var bounce: Bool
	var loopDelay: Double
}

struct BatchConversionResult: Sendable {
	let data: Data
	let dimensions: (width: Int, height: Int)
	let frameRate: Int
	let quality: Double
}

enum BatchSizeOptimizer {
	struct Preset: Sendable {
		let fraction: Double
		let fps: Int
		let quality: Double
	}

	// Keeps framerate (20-24 fps) and quality (85-95%) high, scaling resolution smoothly down first.
	private static let framerateAndQualityLadder: [Preset] = [
		Preset(fraction: 1.000, fps: 24, quality: 0.95),
		Preset(fraction: 1.000, fps: 24, quality: 0.90),
		Preset(fraction: 1.000, fps: 20, quality: 0.95),
		Preset(fraction: 1.000, fps: 20, quality: 0.90),
		Preset(fraction: 0.889, fps: 20, quality: 0.90),
		Preset(fraction: 0.833, fps: 20, quality: 0.90),
		Preset(fraction: 0.750, fps: 20, quality: 0.90),
		Preset(fraction: 0.667, fps: 20, quality: 0.90),
		Preset(fraction: 0.600, fps: 20, quality: 0.90),
		Preset(fraction: 0.556, fps: 20, quality: 0.90),
		Preset(fraction: 0.500, fps: 20, quality: 0.90),
		Preset(fraction: 0.500, fps: 20, quality: 0.85),
		Preset(fraction: 0.444, fps: 20, quality: 0.90),
		Preset(fraction: 0.444, fps: 20, quality: 0.85),
		Preset(fraction: 0.400, fps: 20, quality: 0.85),
		Preset(fraction: 0.370, fps: 20, quality: 0.85),
		Preset(fraction: 0.333, fps: 20, quality: 0.85),
		Preset(fraction: 0.333, fps: 18, quality: 0.85),
		Preset(fraction: 0.300, fps: 18, quality: 0.85),
		Preset(fraction: 0.280, fps: 16, quality: 0.85),
		Preset(fraction: 0.250, fps: 16, quality: 0.85),
		Preset(fraction: 0.222, fps: 16, quality: 0.80),
		Preset(fraction: 0.200, fps: 15, quality: 0.80),
		Preset(fraction: 0.167, fps: 12, quality: 0.75),
		Preset(fraction: 0.133, fps: 10, quality: 0.70),
		Preset(fraction: 0.100, fps: 8, quality: 0.60)
	]

	// Balanced trade-off across resolution, framerate, and quality.
	private static let balancedLadder: [Preset] = [
		Preset(fraction: 1.000, fps: 20, quality: 0.90),
		Preset(fraction: 1.000, fps: 20, quality: 0.85),
		Preset(fraction: 1.000, fps: 16, quality: 0.85),
		Preset(fraction: 1.000, fps: 15, quality: 0.80),
		Preset(fraction: 0.889, fps: 16, quality: 0.85),
		Preset(fraction: 0.833, fps: 16, quality: 0.85),
		Preset(fraction: 0.833, fps: 15, quality: 0.80),
		Preset(fraction: 0.750, fps: 16, quality: 0.85),
		Preset(fraction: 0.750, fps: 15, quality: 0.80),
		Preset(fraction: 0.667, fps: 16, quality: 0.85),
		Preset(fraction: 0.667, fps: 15, quality: 0.80),
		Preset(fraction: 0.667, fps: 12, quality: 0.80),
		Preset(fraction: 0.600, fps: 15, quality: 0.80),
		Preset(fraction: 0.556, fps: 15, quality: 0.80),
		Preset(fraction: 0.556, fps: 12, quality: 0.80),
		Preset(fraction: 0.500, fps: 15, quality: 0.80),
		Preset(fraction: 0.500, fps: 12, quality: 0.80),
		Preset(fraction: 0.500, fps: 12, quality: 0.75),
		Preset(fraction: 0.444, fps: 12, quality: 0.75),
		Preset(fraction: 0.444, fps: 12, quality: 0.70),
		Preset(fraction: 0.400, fps: 12, quality: 0.70),
		Preset(fraction: 0.370, fps: 10, quality: 0.70),
		Preset(fraction: 0.333, fps: 10, quality: 0.65),
		Preset(fraction: 0.296, fps: 10, quality: 0.60),
		Preset(fraction: 0.250, fps: 8, quality: 0.55),
		Preset(fraction: 0.200, fps: 8, quality: 0.50),
		Preset(fraction: 0.150, fps: 6, quality: 0.45),
		Preset(fraction: 0.120, fps: 5, quality: 0.40)
	]

	// Holds pixel dimensions larger while stepping framerate and quality down first.
	private static let resolutionLadder: [Preset] = [
		Preset(fraction: 1.000, fps: 20, quality: 0.90),
		Preset(fraction: 1.000, fps: 16, quality: 0.85),
		Preset(fraction: 1.000, fps: 14, quality: 0.80),
		Preset(fraction: 1.000, fps: 12, quality: 0.75),
		Preset(fraction: 1.000, fps: 10, quality: 0.70),
		Preset(fraction: 0.889, fps: 12, quality: 0.75),
		Preset(fraction: 0.889, fps: 10, quality: 0.70),
		Preset(fraction: 0.833, fps: 10, quality: 0.70),
		Preset(fraction: 0.750, fps: 12, quality: 0.75),
		Preset(fraction: 0.750, fps: 10, quality: 0.70),
		Preset(fraction: 0.667, fps: 12, quality: 0.75),
		Preset(fraction: 0.667, fps: 10, quality: 0.70),
		Preset(fraction: 0.667, fps: 10, quality: 0.65),
		Preset(fraction: 0.600, fps: 10, quality: 0.65),
		Preset(fraction: 0.556, fps: 10, quality: 0.65),
		Preset(fraction: 0.500, fps: 10, quality: 0.65),
		Preset(fraction: 0.500, fps: 8, quality: 0.60),
		Preset(fraction: 0.444, fps: 8, quality: 0.60),
		Preset(fraction: 0.400, fps: 8, quality: 0.55),
		Preset(fraction: 0.333, fps: 8, quality: 0.55),
		Preset(fraction: 0.250, fps: 8, quality: 0.50),
		Preset(fraction: 0.200, fps: 6, quality: 0.45),
		Preset(fraction: 0.150, fps: 5, quality: 0.40)
	]

	static func ladder(for priority: BatchOptimizationPriority) -> [Preset] {
		switch priority {
		case .framerateAndQuality:
			framerateAndQualityLadder
		case .balanced:
			balancedLadder
		case .resolution:
			resolutionLadder
		}
	}

	static func convert(
		asset: AVAsset,
		sourceURL: URL,
		metadata: AVAsset.VideoMetadata,
		options: BatchConversionOptions,
		onProgress: @escaping @Sendable (Double, String) -> Void
	) async throws -> BatchConversionResult {
		let sourceWidth = max(4, Int(metadata.dimensions.width.rounded()))
		let sourceHeight = max(4, Int(metadata.dimensions.height.rounded()))
		let sourceMaxFPS = Int(metadata.frameRate.rounded().clamped(to: Constants.allowedFrameRate))

		guard let maxFileSizeMB = options.maxFileSizeMB, maxFileSizeMB > 0 else {
			let dimensions = options.dimensionBounds.boundedDimensions(
				sourceWidth: sourceWidth,
				sourceHeight: sourceHeight
			)
			let effectiveFPS = options.frameRate.clamped(to: 3...max(3, sourceMaxFPS))
			let statusText = "\(dimensions.width)×\(dimensions.height) · \(effectiveFPS) fps"

			let conversion = GIFGenerator.Conversion(
				asset: asset,
				sourceURL: sourceURL,
				quality: options.quality.clamped(to: 0.1...1.0),
				dimensions: dimensions,
				frameRate: effectiveFPS,
				loop: options.loop,
				bounce: options.bounce,
				loopDelay: options.loopDelay,
				trackPreferredTransform: metadata.trackPreferredTransform
			)

			let data = try await GIFGenerator.run(conversion) { progress in
				onProgress(progress, statusText)
			}

			return BatchConversionResult(
				data: data,
				dimensions: dimensions,
				frameRate: effectiveFPS,
				quality: options.quality.clamped(to: 0.1...1.0)
			)
		}

		return try await convertWithSizeTarget(
			asset: asset,
			sourceURL: sourceURL,
			metadata: metadata,
			sourceWidth: sourceWidth,
			sourceHeight: sourceHeight,
			sourceMaxFPS: sourceMaxFPS,
			maxFileSizeMB: maxFileSizeMB,
			options: options,
			onProgress: onProgress
		)
	}

	private static func convertWithSizeTarget(
		asset: AVAsset,
		sourceURL: URL,
		metadata: AVAsset.VideoMetadata,
		sourceWidth: Int,
		sourceHeight: Int,
		sourceMaxFPS: Int,
		maxFileSizeMB: Double,
		options: BatchConversionOptions,
		onProgress: @escaping @Sendable (Double, String) -> Void
	) async throws -> BatchConversionResult {
		// Decimal MB with a 0.4% margin so Finder and uploaders strictly see <= maxFileSizeMB.
		let exactLimitBytes = Int((maxFileSizeMB * 1_000_000).rounded())
		let targetBytes = max(50_000, Int((Double(exactLimitBytes) * 0.996).rounded()))
		let sweetSpotMinBytes = Int((Double(targetBytes) * 0.88).rounded())

		let durationSeconds = max(0.1, metadata.duration.toTimeInterval) * (options.bounce ? 2.0 : 1.0)
		let baseMaxDimensions = options.dimensionBounds.boundedDimensions(
			sourceWidth: sourceWidth,
			sourceHeight: sourceHeight,
			scaleFraction: 1.0
		)

		let activeLadder = ladder(for: options.optimizationPriority)
		let startIndex = estimateStartIndex(
			ladder: activeLadder,
			baseWidth: baseMaxDimensions.width,
			baseHeight: baseMaxDimensions.height,
			durationSeconds: durationSeconds,
			sourceMaxFPS: sourceMaxFPS,
			targetBytes: targetBytes
		)

		// Binary search typically completes in 4-6 passes.
		let estimatedTotalPasses = 5.0
		var attemptCount = 0
		var cache = [Int: BatchConversionResult]()

		func runPass(preset: Preset) async throws -> BatchConversionResult {
			try Task.checkCancellation()
			attemptCount += 1
			let currentAttempt = attemptCount

			let dimensions = options.dimensionBounds.boundedDimensions(
				sourceWidth: sourceWidth,
				sourceHeight: sourceHeight,
				scaleFraction: preset.fraction
			)
			let effectiveFPS = preset.fps.clamped(to: 3...max(3, sourceMaxFPS))
			let clampedQuality = preset.quality.clamped(to: 0.1...1.0)
			let passLabel = "Pass \(currentAttempt) · \(dimensions.width)×\(dimensions.height) @ \(effectiveFPS) fps"

			let conversion = GIFGenerator.Conversion(
				asset: asset,
				sourceURL: sourceURL,
				quality: clampedQuality,
				dimensions: dimensions,
				frameRate: effectiveFPS,
				loop: options.loop,
				bounce: options.bounce,
				loopDelay: options.loopDelay,
				trackPreferredTransform: metadata.trackPreferredTransform
			)

			let data = try await GIFGenerator.run(conversion) { passProgress in
				let denominator = max(estimatedTotalPasses, Double(currentAttempt) + 0.5)
				let overallProgress = ((Double(currentAttempt - 1) + passProgress) / denominator).clamped(to: 0...0.98)
				onProgress(overallProgress, passLabel)
			}

			return BatchConversionResult(
				data: data,
				dimensions: dimensions,
				frameRate: effectiveFPS,
				quality: clampedQuality
			)
		}

		func evaluate(index: Int) async throws -> BatchConversionResult {
			if let cached = cache[index] {
				return cached
			}

			let result = try await runPass(preset: activeLadder[index])
			cache[index] = result
			return result
		}

		let initialResult = try await evaluate(index: startIndex)
		let bestIndex: Int

		if initialResult.data.count <= targetBytes {
			if startIndex == 0 {
				bestIndex = 0
			} else {
				var low = 0
				var high = startIndex
				while low < high {
					let mid = (low + high) / 2
					let midResult = try await evaluate(index: mid)
					if midResult.data.count <= targetBytes {
						high = mid
					} else {
						low = mid + 1
					}
				}
				bestIndex = high
			}
		} else {
			var low = min(startIndex + 1, activeLadder.count - 1)
			var high = activeLadder.count - 1
			while low < high {
				let mid = (low + high) / 2
				let midResult = try await evaluate(index: mid)
				if midResult.data.count <= targetBytes {
					high = mid
				} else {
					low = mid + 1
				}
			}

			let smallestResult = try await evaluate(index: high)
			bestIndex = high

			if smallestResult.data.count > exactLimitBytes {
				let actualMB = (Double(smallestResult.data.count) / 1_000_000).formatted(.number.precision(.fractionLength(2)))
				let limitMB = maxFileSizeMB.formatted(.number.precision(.fractionLength(0...2)))
				throw NSError.appError(
					"Could not fit under \(limitMB) MB.",
					recoverySuggestion: "Smallest conversion was \(actualMB) MB. Try a larger max file size or smaller max dimensions."
				)
			}
		}

		guard var bestResult = cache[bestIndex] else {
			throw NSError.appError("Batch optimization failed to produce output.")
		}

		var bestPreset = activeLadder[bestIndex]

		// Fine-tune upward when meaningful headroom remains.
		if bestIndex > 0, bestResult.data.count < sweetSpotMinBytes {
			let upperPreset = activeLadder[bestIndex - 1]
			var fineCandidate: Preset?

			if upperPreset.fraction == bestPreset.fraction, upperPreset.fps == bestPreset.fps {
				let midQuality = ((upperPreset.quality + bestPreset.quality) / 2.0 * 100).rounded() / 100
				if midQuality > bestPreset.quality + 0.01 {
					fineCandidate = Preset(fraction: bestPreset.fraction, fps: bestPreset.fps, quality: midQuality)
				}
			} else {
				let ratio = sqrt((Double(targetBytes) * 0.96) / Double(max(bestResult.data.count, 1)))
				let newFraction = min(1.0, bestPreset.fraction * min(ratio, 1.18))
				if newFraction > bestPreset.fraction + 0.02 {
					fineCandidate = Preset(fraction: newFraction, fps: bestPreset.fps, quality: bestPreset.quality)
				} else if bestPreset.quality < 0.95 {
					fineCandidate = Preset(
						fraction: bestPreset.fraction,
						fps: bestPreset.fps,
						quality: min(0.95, bestPreset.quality + 0.05)
					)
				}
			}

			if let fineCandidate {
				let fineResult = try await runPass(preset: fineCandidate)
				if fineResult.data.count <= targetBytes {
					bestResult = fineResult
					bestPreset = fineCandidate
				}
			}
		}

		onProgress(1.0, "\(bestResult.dimensions.width)×\(bestResult.dimensions.height) · \(bestResult.frameRate) fps")
		return bestResult
	}

	private static func estimateStartIndex(
		ladder: [Preset],
		baseWidth: Int,
		baseHeight: Int,
		durationSeconds: Double,
		sourceMaxFPS: Int,
		targetBytes: Int
	) -> Int {
		for (index, preset) in ladder.enumerated() {
			let effectiveFPS = Double(preset.fps.clamped(to: 3...max(3, sourceMaxFPS)))
			let scaledWidth = Double(baseWidth) * preset.fraction
			let scaledHeight = Double(baseHeight) * preset.fraction
			let qualityFactor = pow(preset.quality / 0.85, 1.6)
			let estimatedBytes = 0.16 * scaledWidth * scaledHeight * effectiveFPS * durationSeconds * qualityFactor

			if estimatedBytes <= Double(targetBytes) * 1.15 {
				return index
			}
		}

		return ladder.count - 1
	}
}
