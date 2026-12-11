import SwiftUI
import UniformTypeIdentifiers

struct BatchQueueDrawer: View {
	@Environment(BatchQueueState.self) private var batchQueue
	@Default(.batchMaxFileSizeEnabled) private var isMaxFileSizeEnabled
	@Default(.batchMaxFileSizeMB) private var maxFileSizeMB
	@Default(.batchOptimizationPriority) private var optimizationPriorityRawValue
	@Default(.batchMaxWidthEnabled) private var isMaxWidthEnabled
	@Default(.batchMaxWidth) private var maxWidth
	@Default(.batchMaxHeightEnabled) private var isMaxHeightEnabled
	@Default(.batchMaxHeight) private var maxHeight
	@Default(.outputFPS) private var outputFPS
	@Default(.outputQuality) private var outputQuality
	@Default(.loopGIF) private var loopGIF
	@Default(.bounceGIF) private var bounceGIF

	@State private var maxFileSizeText = ""
	@State private var isDropTargeted = false

	private let numberFieldFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular)

	var body: some View {
		VStack(spacing: 0) {
			header
			Divider()
			settingsSection
			Divider()
			queueList
			Divider()
			footer
		}
		.background(.ultraThickMaterial)
		.overlay {
			if isDropTargeted {
				RoundedRectangle(cornerRadius: 8)
					.strokeBorder(Color.accentColor, lineWidth: 3)
					.padding(4)
					.allowsHitTesting(false)
			}
		}
		.onDrop(
			of: [UTType.fileURL.identifier],
			delegate: AnyDropDelegate(
				isTargeted: $isDropTargeted.animation(.easeInOut(duration: 0.15)),
				onValidate: { $0.hasFileURLs },
				onPerform: { dropInfo in
					let providers = dropInfo.itemProviders(for: [.fileURL])
					guard !providers.isEmpty else {
						return false
					}

					batchQueue.enqueue(itemProviders: providers, openDrawer: true)
					return true
				}
			)
		)
		.onAppear {
			syncMaxFileSizeText()
		}
		.onChange(of: maxFileSizeMB) {
			let parsed = Double(maxFileSizeText.trimmingCharacters(in: .whitespaces))
			if parsed != maxFileSizeMB {
				syncMaxFileSizeText()
			}
		}
	}

	private var header: some View {
		HStack(spacing: 8) {
			Label("Batch Queue", systemImage: "list.bullet.rectangle")
				.font(.headline)
				.lineLimit(1)

			if batchQueue.hasItems {
				Text("\(batchQueue.completedCount)/\(batchQueue.items.count)")
					.font(.caption.monospacedDigit())
					.foregroundStyle(.secondary)
					.padding(.horizontal, 6)
					.padding(.vertical, 2)
					.background(.quaternary, in: .capsule)
			}

			Spacer()

			Button("Clear") {
				batchQueue.clearQueue()
			}
			.buttonStyle(.borderless)
			.controlSize(.small)
			.disabled(!batchQueue.hasItems)
			.help("Clear all items from the queue")

			Button {
				batchQueue.isDrawerPresented = false
			} label: {
				Image(systemName: "xmark")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(.secondary)
			}
			.buttonStyle(.borderless)
			.help("Hide Queue Drawer")
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}

	private var settingsSection: some View {
		VStack(alignment: .leading, spacing: 10) {
			// Output folder selector
			HStack(spacing: 6) {
				Text("Output")
					.font(.callout)
					.foregroundStyle(.secondary)

				Spacer()

				Button {
					batchQueue.revealOutputDirectory()
				} label: {
					HStack(spacing: 4) {
						Image(systemName: "folder.fill")
							.foregroundStyle(.secondary)
						Text(batchQueue.outputDirectoryURL.lastPathComponent)
							.lineLimit(1)
							.truncationMode(.middle)
					}
					.font(.callout)
				}
				.buttonStyle(.plain)
				.help(batchQueue.outputDirectoryURL.path(percentEncoded: false))

				Button("Choose…") {
					batchQueue.chooseOutputDirectory()
				}
				.controlSize(.small)
			}

			Divider()

			// Max file size toggle + MB text field
			HStack(spacing: 8) {
				Toggle("Max file size", isOn: $isMaxFileSizeEnabled)
					.toggleStyle(.checkbox)
					.font(.callout)

				Spacer()

				TextField("50", text: $maxFileSizeText)
					.textFieldStyle(.roundedBorder)
					.font(.callout.monospacedDigit())
					.multilineTextAlignment(.trailing)
					.frame(width: 68)
					.disabled(!isMaxFileSizeEnabled)
					.onChange(of: maxFileSizeText) {
						applyMaxFileSizeText()
					}
					.onSubmit {
						commitMaxFileSizeText()
					}

				Text("MB")
					.font(.callout)
					.foregroundStyle(isMaxFileSizeEnabled ? .primary : .tertiary)
					.frame(width: 22, alignment: .leading)
			}

			// Max width toggle + px text field
			HStack(spacing: 8) {
				Toggle("Max width", isOn: $isMaxWidthEnabled)
					.toggleStyle(.checkbox)
					.font(.callout)

				Spacer()

				IntTextField(
					value: $maxWidth,
					minMax: 16...16_384,
					delta: 10,
					alternativeDelta: 100,
					alignment: .right,
					font: numberFieldFont
				)
				.frame(width: 68, height: 22)
				.disabled(!isMaxWidthEnabled)
				.opacity(isMaxWidthEnabled ? 1 : 0.45)

				Text("px")
					.font(.callout)
					.foregroundStyle(isMaxWidthEnabled ? .primary : .tertiary)
					.frame(width: 22, alignment: .leading)
			}

			// Max height toggle + px text field
			HStack(spacing: 8) {
				Toggle("Max height", isOn: $isMaxHeightEnabled)
					.toggleStyle(.checkbox)
					.font(.callout)

				Spacer()

				IntTextField(
					value: $maxHeight,
					minMax: 16...16_384,
					delta: 10,
					alternativeDelta: 100,
					alignment: .right,
					font: numberFieldFont
				)
				.frame(width: 68, height: 22)
				.disabled(!isMaxHeightEnabled)
				.opacity(isMaxHeightEnabled ? 1 : 0.45)

				Text("px")
					.font(.callout)
					.foregroundStyle(isMaxHeightEnabled ? .primary : .tertiary)
					.frame(width: 22, alignment: .leading)
			}

			Divider()

			if isMaxFileSizeEnabled {
				let formattedMB = maxFileSizeMB.formatted(.number.precision(.fractionLength(0...2)))
				VStack(alignment: .leading, spacing: 6) {
					HStack(spacing: 8) {
						Text("Priority")
							.font(.callout)
							.foregroundStyle(.secondary)
						Spacer()
						Picker("Priority", selection: optimizationPriorityBinding) {
							ForEach(BatchOptimizationPriority.allCases) { priority in
								Text(priority.title)
									.tag(priority)
							}
						}
						.labelsHidden()
						.controlSize(.small)
						.frame(width: 168)
					}

					Text(selectedOptimizationPriority.summary(limitMB: formattedMB))
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			} else {
				VStack(spacing: 6) {
					HStack(spacing: 8) {
						Text("FPS")
							.font(.callout)
							.foregroundStyle(.secondary)
							.frame(width: 48, alignment: .leading)
						Slider(value: $outputFPS.intToDouble, in: Constants.allowedFrameRate)
							.controlSize(.small)
						Text("\(outputFPS)")
							.font(.callout.monospacedDigit())
							.frame(width: 34, alignment: .trailing)
					}

					HStack(spacing: 8) {
						Text("Quality")
							.font(.callout)
							.foregroundStyle(.secondary)
							.frame(width: 48, alignment: .leading)
						Slider(value: $outputQuality, in: 0.1...1)
							.controlSize(.small)
						Text(outputQuality.formatted(.percent.noFraction))
							.font(.callout.monospacedDigit())
							.frame(width: 34, alignment: .trailing)
					}
				}
			}

			HStack(spacing: 14) {
				Toggle("Loop forever", isOn: $loopGIF)
					.toggleStyle(.checkbox)
					.font(.callout)
				Toggle("Bounce", isOn: $bounceGIF)
					.toggleStyle(.checkbox)
					.font(.callout)
				Spacer()
			}
		}
		.padding(14)
		.disabled(batchQueue.isProcessing)
	}

	private var queueList: some View {
		Group {
			if batchQueue.items.isEmpty {
				VStack(spacing: 10) {
					Image(systemName: "film.stack")
						.font(.system(size: 28))
						.foregroundStyle(.tertiary)
					Text("Drop multiple videos here")
						.font(.callout.weight(.medium))
						.foregroundStyle(.secondary)
					Text("or click Add to build a batch queue")
						.font(.caption)
						.foregroundStyle(.tertiary)
					Button("Add Videos…") {
						batchQueue.chooseVideos()
					}
					.controlSize(.small)
					.padding(.top, 2)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(20)
			} else {
				ScrollView {
					LazyVStack(spacing: 6) {
						ForEach(batchQueue.items) { item in
							BatchQueueItemRow(item: item)
						}
					}
					.padding(10)
				}
			}
		}
	}

	private var footer: some View {
		HStack(spacing: 8) {
			Button {
				batchQueue.chooseVideos()
			} label: {
				Label("Add…", systemImage: "plus")
			}
			.controlSize(.regular)

			Spacer()

			if batchQueue.isProcessing {
				Button(role: .destructive) {
					batchQueue.stopBatch()
				} label: {
					Label("Stop", systemImage: "stop.fill")
				}
				.controlSize(.regular)
			} else {
				Button {
					batchQueue.startBatch()
				} label: {
					Text(batchQueue.queuedCount > 0 ? "Convert (\(batchQueue.queuedCount))" : "Convert")
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.regular)
				.disabled(!batchQueue.canStartBatch)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}

	private var selectedOptimizationPriority: BatchOptimizationPriority {
		BatchOptimizationPriority(rawValue: optimizationPriorityRawValue) ?? .framerateAndQuality
	}

	private var optimizationPriorityBinding: Binding<BatchOptimizationPriority> {
		Binding(
			get: { selectedOptimizationPriority },
			set: { optimizationPriorityRawValue = $0.rawValue }
		)
	}

	private func syncMaxFileSizeText() {
		if maxFileSizeMB.rounded() == maxFileSizeMB {
			maxFileSizeText = "\(Int(maxFileSizeMB))"
		} else {
			maxFileSizeText = maxFileSizeMB.formatted(.number.precision(.fractionLength(1...2)))
		}
	}

	private func applyMaxFileSizeText() {
		let filtered = maxFileSizeText.filter { $0.isNumber || $0 == "." }
		if filtered != maxFileSizeText {
			maxFileSizeText = filtered
		}

		if let parsed = Double(filtered), parsed > 0 {
			maxFileSizeMB = parsed.clamped(to: 0.1...10_000)
		}
	}

	private func commitMaxFileSizeText() {
		if let parsed = Double(maxFileSizeText), parsed > 0 {
			maxFileSizeMB = parsed.clamped(to: 0.1...10_000)
		}

		syncMaxFileSizeText()
	}
}

private struct BatchQueueItemRow: View {
	@Environment(BatchQueueState.self) private var batchQueue
	@State private var isHovered = false
	let item: BatchQueueItem

	private var isSelected: Bool {
		batchQueue.selectedItemID == item.id
	}

	var body: some View {
		HStack(spacing: 10) {
			HStack(spacing: 10) {
				thumbnailView

				VStack(alignment: .leading, spacing: 3) {
					Text(item.filename)
						.font(.callout.weight(.medium))
						.lineLimit(1)
						.truncationMode(.middle)

					statusDetailView
				}

				Spacer(minLength: 4)
			}
			.contentShape(.rect)
			.onTapGesture {
				batchQueue.selectItem(item)
			}
			.accessibilityAddTraits(.isButton)

			trailingActionView
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 8)
		.background(rowBackground, in: .rect(cornerRadius: 8))
		.overlay {
			RoundedRectangle(cornerRadius: 8)
				.strokeBorder(
					isSelected ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.2),
					lineWidth: isSelected ? 1.5 : 0.5
				)
		}
		.onHover {
			isHovered = $0
		}
	}

	private var rowBackground: AnyShapeStyle {
		if isSelected {
			AnyShapeStyle(Color.accentColor.opacity(0.14))
		} else if isHovered {
			AnyShapeStyle(Color.primary.opacity(0.05))
		} else {
			AnyShapeStyle(.background.opacity(0.6))
		}
	}

	private var thumbnailView: some View {
		Group {
			if let thumbnail = item.thumbnail {
				Image(nsImage: thumbnail)
					.resizable()
					.scaledToFill()
			} else {
				ZStack {
					Color.secondary.opacity(0.15)
					Image(systemName: "film")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}
		.frame(width: 44, height: 32)
		.clipShape(.rect(cornerRadius: 5))
	}

	@ViewBuilder
	private var statusDetailView: some View {
		switch item.status {
		case .queued:
			Text(sourceInfoText ?? "Waiting in queue")
				.font(.caption)
				.foregroundStyle(.secondary)
				.lineLimit(1)
		case .converting(let progress, let detail):
			VStack(alignment: .leading, spacing: 3) {
				HStack(spacing: 6) {
					ProgressView(value: progress, total: 1)
						.progressViewStyle(.linear)
						.controlSize(.small)
					Text("\(Int((progress * 100).rounded()))%")
						.font(.caption2.monospacedDigit())
						.foregroundStyle(.secondary)
						.frame(width: 28, alignment: .trailing)
				}

				Text(detail)
					.font(.caption2)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		case .completed(let info):
			let sizeFormatted = info.fileSize.formatted(.byteCount(style: .file))
			Text("\(info.width)×\(info.height) · \(info.frameRate) fps · \(sizeFormatted)")
				.font(.caption.monospacedDigit())
				.foregroundStyle(.secondary)
				.lineLimit(1)
		case .cancelled:
			Text("Cancelled")
				.font(.caption)
				.foregroundStyle(.secondary)
		case .failed(let message):
			Text(message)
				.font(.caption)
				.foregroundStyle(.red)
				.lineLimit(2)
				.help(message)
		}
	}

	@ViewBuilder
	private var trailingActionView: some View {
		switch item.status {
		case .queued:
			Button {
				batchQueue.cancelItem(item.id)
			} label: {
				Image(systemName: "xmark.circle")
					.foregroundStyle(.secondary)
			}
			.buttonStyle(.borderless)
			.help("Cancel queued conversion")
		case .converting:
			Button {
				batchQueue.cancelItem(item.id)
			} label: {
				Image(systemName: "xmark.circle.fill")
					.foregroundStyle(.secondary)
			}
			.buttonStyle(.borderless)
			.help("Cancel conversion")
		case .completed(let info):
			HStack(spacing: 6) {
				Button {
					NSWorkspace.shared.activateFileViewerSelecting([info.outputURL])
				} label: {
					Image(systemName: "folder")
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.borderless)
				.help("Show in Finder")

				Image(systemName: "checkmark.circle.fill")
					.foregroundStyle(.green)
					.font(.system(size: 16))
					.help("Conversion complete")
			}
		case .cancelled, .failed:
			HStack(spacing: 6) {
				Button {
					batchQueue.retryItem(item.id)
				} label: {
					Image(systemName: "arrow.clockwise")
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.borderless)
				.help("Re-queue video")

				Button {
					batchQueue.removeItem(item.id)
				} label: {
					Image(systemName: "xmark")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.borderless)
				.help("Remove from queue")
			}
		}
	}

	private var sourceInfoText: String? {
		var parts = [String]()
		if let dimensions = item.sourceDimensions {
			parts.append("\(Int(dimensions.width.rounded()))×\(Int(dimensions.height.rounded()))")
		}

		if let duration = item.sourceDuration {
			let seconds = duration.toTimeInterval
			parts.append("\(seconds.formatted(.number.precision(.fractionLength(1))))s")
		}

		return parts.isEmpty ? nil : parts.joined(separator: " · ")
	}
}
