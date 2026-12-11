import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import DockProgress

@MainActor
@Observable
final class BatchQueueItem: Identifiable {
	struct CompletedInfo: Equatable {
		let outputURL: URL
		let fileSize: Int
		let width: Int
		let height: Int
		let frameRate: Int
	}

	enum Status: Equatable {
		case queued
		case converting(progress: Double, detail: String)
		case completed(CompletedInfo)
		case cancelled
		case failed(String)

		var isQueued: Bool {
			if case .queued = self {
				return true
			}

			return false
		}

		var isConverting: Bool {
			if case .converting = self {
				return true
			}

			return false
		}

		var isCompleted: Bool {
			if case .completed = self {
				return true
			}

			return false
		}
	}

	let id = UUID()
	let sourceURL: URL
	var thumbnail: NSImage?
	var sourceDimensions: CGSize?
	var sourceDuration: Duration?
	var cachedAsset: AVAsset?
	var cachedMetadata: AVAsset.VideoMetadata?
	var status = Status.queued

	var filename: String {
		sourceURL.lastPathComponent
	}

	init(sourceURL: URL) {
		self.sourceURL = sourceURL
	}
}

@MainActor
@Observable
final class BatchQueueState {
	static let shared = BatchQueueState()

	var isDrawerPresented = false
	var items = [BatchQueueItem]()
	var selectedItemID: UUID?
	var isProcessing = false
	var outputDirectoryURL: URL

	private var batchTask: Task<Void, Never>?
	private var activeItemTask: Task<Void, Never>?
	private var activeItemID: UUID?
	private var didStartOutputDirectorySecurityScope = false

	var queuedCount: Int {
		items.count { $0.status.isQueued }
	}

	var completedCount: Int {
		items.count { $0.status.isCompleted }
	}

	var pendingOrActiveCount: Int {
		items.count { $0.status.isQueued || $0.status.isConverting }
	}

	var hasItems: Bool {
		!items.isEmpty
	}

	var canStartBatch: Bool {
		!isProcessing && queuedCount > 0
	}

	private init() {
		outputDirectoryURL = Self.restoreOutputDirectory()
	}

	func toggleDrawer() {
		isDrawerPresented.toggle()
	}

	func enqueue(urls: [URL], openDrawer: Bool = true) {
		let movieURLs = expandVideoURLs(from: urls)
		guard !movieURLs.isEmpty else {
			return
		}

		if openDrawer {
			isDrawerPresented = true
		}

		var addedItems = [BatchQueueItem]()

		for url in movieURLs {
			_ = url.startAccessingSecurityScopedResource()

			let isDuplicatePending = items.contains {
				$0.sourceURL.standardizedFileURL == url.standardizedFileURL
					&& ($0.status.isQueued || $0.status.isConverting)
			}

			guard !isDuplicatePending else {
				continue
			}

			let item = BatchQueueItem(sourceURL: url)
			items.append(item)
			addedItems.append(item)
		}

		for item in addedItems {
			loadPreviewInfo(for: item)
		}

		// Automatically load the first queued video into the main preview pane if nothing is open yet.
		if AppState.shared.navigationPath.isEmpty, let firstItem = addedItems.first ?? items.first {
			selectItem(firstItem)
		}
	}

	func selectItem(_ item: BatchQueueItem) {
		selectedItemID = item.id
		AppState.shared.openForPreview(
			item.sourceURL,
			cachedAsset: item.cachedAsset,
			cachedMetadata: item.cachedMetadata
		) { asset, metadata in
			item.cachedAsset = asset
			item.cachedMetadata = metadata
			item.sourceDimensions = metadata.dimensions
			item.sourceDuration = metadata.duration
		}
	}

	func enqueue(itemProviders: [NSItemProvider], openDrawer: Bool = true) {
		guard !itemProviders.isEmpty else {
			return
		}

		if openDrawer {
			isDrawerPresented = true
		}

		Task {
			var resolvedURLs = [URL]()
			for provider in itemProviders {
				if let url = await provider.getURL() {
					resolvedURLs.append(url)
				}
			}

			enqueue(urls: resolvedURLs, openDrawer: openDrawer)
		}
	}

	func chooseVideos() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = true
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = true
		panel.allowedContentTypes = Device.supportedVideoTypes
		panel.message = "Choose video files or folders to add to the batch queue"
		panel.prompt = "Add to Queue"

		guard panel.runModal() == .OK else {
			return
		}

		enqueue(urls: panel.urls, openDrawer: true)
	}

	func chooseOutputDirectory() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.allowsMultipleSelection = false
		panel.canCreateDirectories = true
		panel.directoryURL = outputDirectoryURL
		panel.message = "Choose a folder where batch-converted GIFs will be saved"
		panel.prompt = "Choose Folder"

		guard
			panel.runModal() == .OK,
			let selectedURL = panel.url
		else {
			return
		}

		setOutputDirectory(selectedURL)
	}

	func revealOutputDirectory() {
		NSWorkspace.shared.activateFileViewerSelecting([outputDirectoryURL])
	}

	func startBatch() {
		guard canStartBatch else {
			return
		}

		isProcessing = true

		batchTask = Task {
			defer {
				isProcessing = false
				activeItemID = nil
				activeItemTask = nil
				batchTask = nil
				DockProgress.resetProgress()
			}

			while !Task.isCancelled {
				guard let nextItem = items.first(where: \.status.isQueued) else {
					break
				}

				await process(item: nextItem)
			}
		}
	}

	func stopBatch() {
		batchTask?.cancel()
		activeItemTask?.cancel()
		batchTask = nil
		activeItemTask = nil
		isProcessing = false
		DockProgress.resetProgress()
	}

	/**
	Cancels a queued item that hasn't started yet, or cancels the currently running item while allowing the rest of the batch to continue.
	*/
	func cancelItem(_ id: UUID) {
		guard let item = items.first(where: { $0.id == id }) else {
			return
		}

		switch item.status {
		case .queued:
			item.status = .cancelled
		case .converting:
			if activeItemID == id {
				activeItemTask?.cancel()
			}
			item.status = .cancelled
		case .completed, .cancelled, .failed:
			break
		}
	}

	func retryItem(_ id: UUID) {
		guard let item = items.first(where: { $0.id == id }) else {
			return
		}

		switch item.status {
		case .cancelled, .failed:
			item.status = .queued
		case .queued, .converting, .completed:
			break
		}
	}

	func removeItem(_ id: UUID) {
		if activeItemID == id {
			activeItemTask?.cancel()
		}

		let removedWasSelected = selectedItemID == id
		items.removeAll { $0.id == id }

		if removedWasSelected {
			if let nextItem = items.first {
				selectItem(nextItem)
			} else {
				selectedItemID = nil
			}
		}
	}

	func clearQueue() {
		let queuedURLs = Set(items.map(\.sourceURL.standardizedFileURL))
		stopBatch()
		items.removeAll()
		selectedItemID = nil

		if
			let currentEditURL = AppState.shared.currentEditURL?.standardizedFileURL,
			queuedURLs.contains(currentEditURL)
		{
			AppState.shared.navigationPath = []
		}
	}

	private func process(item: BatchQueueItem) async {
		activeItemID = item.id
		item.status = .converting(progress: 0, detail: "Validating…")

		let options = currentOptions()
		let destinationDirectory = outputDirectoryURL
		let itemID = item.id
		let sourceURL = item.sourceURL

		let itemTask = Task { [weak self] in
			do {
				try Task.checkCancellation()

				let (asset, metadata): (AVAsset, AVAsset.VideoMetadata)
				if let cachedAsset = item.cachedAsset, let cachedMetadata = item.cachedMetadata {
					asset = cachedAsset
					metadata = cachedMetadata
				} else {
					let validated = try await VideoValidator.validate(sourceURL)
					asset = validated.asset
					metadata = validated.metadata
				}

				await MainActor.run {
					item.cachedAsset = asset
					item.cachedMetadata = metadata
					item.sourceDimensions = metadata.dimensions
					item.sourceDuration = metadata.duration
				}

				let result = try await BatchSizeOptimizer.convert(
					asset: asset,
					sourceURL: sourceURL,
					metadata: metadata,
					options: options
				) { progress, detail in
					Task { @MainActor [weak self] in
						guard let self, item.status.isConverting else {
							return
						}

						item.status = .converting(progress: progress, detail: detail)
						updateDockProgress()
					}
				}

				try Task.checkCancellation()

				try FileManager.default.createDirectory(
					at: destinationDirectory,
					withIntermediateDirectories: true
				)

				let savedURL = try result.data.writeToUniqueFile(
					in: destinationDirectory,
					filename: sourceURL.filenameWithoutExtension,
					contentType: .gif
				)
				try? savedURL.setAppAsItemCreator()

				await MainActor.run {
					item.status = .completed(.init(
						outputURL: savedURL,
						fileSize: result.data.count,
						width: result.dimensions.width,
						height: result.dimensions.height,
						frameRate: result.frameRate
					))
					self?.updateDockProgress()
				}
			} catch {
				await MainActor.run {
					if Task.isCancelled || error.isCancelled {
						if item.status.isConverting {
							item.status = .cancelled
						}
					} else {
						item.status = .failed(error.localizedDescription)
					}

					self?.updateDockProgress()
				}
			}
		}

		activeItemTask = itemTask
		await itemTask.value

		if activeItemID == itemID {
			activeItemID = nil
			activeItemTask = nil
		}
	}

	private func updateDockProgress() {
		let activeTotal = items.count {
			switch $0.status {
			case .queued, .converting, .completed:
				true
			case .cancelled, .failed:
				false
			}
		}

		guard activeTotal > 0 else {
			DockProgress.resetProgress()
			return
		}

		let progressSum = items.reduce(0.0) { partial, item in
			switch item.status {
			case .completed:
				partial + 1.0
			case .converting(let progress, _):
				partial + progress
			case .queued, .cancelled, .failed:
				partial
			}
		}

		DockProgress.progress = (progressSum / Double(activeTotal)).clamped(to: 0...1)
	}

	private func currentOptions() -> BatchConversionOptions {
		let maxFileSizeMB: Double? = Defaults[.batchMaxFileSizeEnabled] && Defaults[.batchMaxFileSizeMB] > 0
			? Defaults[.batchMaxFileSizeMB]
			: nil

		let maxWidth: Int? = Defaults[.batchMaxWidthEnabled] && Defaults[.batchMaxWidth] > 0
			? Defaults[.batchMaxWidth]
			: nil

		let maxHeight: Int? = Defaults[.batchMaxHeightEnabled] && Defaults[.batchMaxHeight] > 0
			? Defaults[.batchMaxHeight]
			: nil

		let optimizationPriority = BatchOptimizationPriority(rawValue: Defaults[.batchOptimizationPriority])
			?? .framerateAndQuality

		let loop: Gifski.Loop = Defaults[.loopGIF] ? .forever : .never

		return BatchConversionOptions(
			maxFileSizeMB: maxFileSizeMB,
			optimizationPriority: optimizationPriority,
			dimensionBounds: BatchDimensionBounds(maxWidth: maxWidth, maxHeight: maxHeight),
			frameRate: Defaults[.outputFPS],
			quality: Defaults[.outputQuality],
			loop: loop,
			bounce: Defaults[.bounceGIF],
			loopDelay: Defaults[.loopDelay]
		)
	}

	private func setOutputDirectory(_ url: URL) {
		if didStartOutputDirectorySecurityScope {
			outputDirectoryURL.stopAccessingSecurityScopedResource()
			didStartOutputDirectorySecurityScope = false
		}

		didStartOutputDirectorySecurityScope = url.startAccessingSecurityScopedResource()
		outputDirectoryURL = url
		Defaults[.batchOutputDirectoryPath] = url.path(percentEncoded: false)
		Defaults[.batchOutputDirectoryBookmark] = try? url.bookmarkData(
			options: .withSecurityScope,
			includingResourceValuesForKeys: nil,
			relativeTo: nil
		)
	}

	private static func restoreOutputDirectory() -> URL {
		if let bookmarkData = Defaults[.batchOutputDirectoryBookmark] {
			var isStale = false
			if
				let resolvedURL = try? URL(
					resolvingBookmarkData: bookmarkData,
					options: .withSecurityScope,
					relativeTo: nil,
					bookmarkDataIsStale: &isStale
				),
				FileManager.default.fileExists(atPath: resolvedURL.path(percentEncoded: false))
			{
				_ = resolvedURL.startAccessingSecurityScopedResource()
				return resolvedURL
			}
		}

		if
			let savedPath = Defaults[.batchOutputDirectoryPath],
			FileManager.default.fileExists(atPath: savedPath)
		{
			return URL(filePath: savedPath, directoryHint: .isDirectory)
		}

		return .downloadsDirectory
	}

	private func expandVideoURLs(from urls: [URL]) -> [URL] {
		var result = [URL]()

		for url in urls {
			var isDirectory: ObjCBool = false
			guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) else {
				continue
			}

			if isDirectory.boolValue {
				let children = (try? FileManager.default.contentsOfDirectory(
					at: url,
					includingPropertiesForKeys: [.contentTypeKey],
					options: [.skipsHiddenFiles]
				)) ?? []

				let sortedMovies = children
					.filter { $0.contentType?.conforms(to: .movie) == true }
					.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

				result.append(contentsOf: sortedMovies)
			} else if url.contentType?.conforms(to: .movie) == true {
				result.append(url)
			}
		}

		return result
	}

	private func loadPreviewInfo(for item: BatchQueueItem) {
		let url = item.sourceURL

		Task.detached(priority: .utility) {
			let asset = AVURLAsset(url: url)
			let metadata = try? await asset.videoMetadata

			let generator = AVAssetImageGenerator(asset: asset)
			generator.appliesPreferredTrackTransform = true
			generator.maximumSize = CGSize(width: 120, height: 90)
			let cgImage = try? await generator.image(at: .zero).image
			let thumbnail = cgImage.map { NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height)) }

			await MainActor.run {
				if let metadata {
					item.sourceDimensions = metadata.dimensions
					item.sourceDuration = metadata.duration
				}

				item.thumbnail = thumbnail
			}
		}
	}
}
