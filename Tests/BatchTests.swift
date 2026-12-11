import Testing
@testable import Gifski

struct BatchTests {
	@Test
	func boundedDimensionsDoesNotUpscale() {
		let bounds = BatchDimensionBounds(maxWidth: 1920, maxHeight: 1080)
		let result = bounds.boundedDimensions(sourceWidth: 1280, sourceHeight: 720)
		#expect(result.width == 1280)
		#expect(result.height == 720)
	}

	@Test
	func boundedDimensionsClampsLandscapeByMaxWidthAndHeight() {
		let bounds = BatchDimensionBounds(maxWidth: 1920, maxHeight: 1080)
		let result = bounds.boundedDimensions(sourceWidth: 3840, sourceHeight: 2160)
		#expect(result.width == 1920)
		#expect(result.height == 1080)
	}

	@Test
	func boundedDimensionsClampsPortraitByMaxHeightOnly() {
		let bounds = BatchDimensionBounds(maxWidth: nil, maxHeight: 1080)
		let result = bounds.boundedDimensions(sourceWidth: 1080, sourceHeight: 1920)
		#expect(result.width == 608)
		#expect(result.height == 1080)
	}

	@Test
	func boundedDimensionsClampsByMaxWidthOnly() {
		let bounds = BatchDimensionBounds(maxWidth: 960, maxHeight: nil)
		let result = bounds.boundedDimensions(sourceWidth: 1920, sourceHeight: 1080)
		#expect(result.width == 960)
		#expect(result.height == 540)
	}

	@Test
	func boundedDimensionsAppliesScaleFractionAndEvenRounding() {
		let bounds = BatchDimensionBounds(maxWidth: 1920, maxHeight: 1080)
		let result = bounds.boundedDimensions(sourceWidth: 1920, sourceHeight: 1080, scaleFraction: 0.5)
		#expect(result.width == 960)
		#expect(result.height == 540)
		#expect(result.width.isMultiple(of: 2))
		#expect(result.height.isMultiple(of: 2))
	}

	@Test
	func boundedDimensionsWithNoLimitsPreservesSource() {
		let bounds = BatchDimensionBounds(maxWidth: nil, maxHeight: nil)
		let result = bounds.boundedDimensions(sourceWidth: 2560, sourceHeight: 1440)
		#expect(result.width == 2560)
		#expect(result.height == 1440)
	}

	@Test
	func optimizationPriorityLaddersAreNonEmptyAndOrdered() {
		for priority in BatchOptimizationPriority.allCases {
			let ladder = BatchSizeOptimizer.ladder(for: priority)
			#expect(!ladder.isEmpty)

			if let first = ladder.first, let last = ladder.last {
				#expect(first.fraction >= last.fraction)
				#expect(first.fps >= last.fps)
				#expect(first.quality >= last.quality)
			}
		}
	}
}
