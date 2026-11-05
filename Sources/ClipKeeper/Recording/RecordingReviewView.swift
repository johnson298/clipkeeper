import AVKit
import ClipKeeperCore
import SwiftUI

/// Nội dung cửa sổ "Xem lại video": thanh công cụ · khung xem (+ lớp crop) · thanh thời gian
/// · thanh dưới (thời lượng, định dạng, Lưu). Phím tắt do `RecordingReviewController` xử lý.
struct RecordingReviewView: View {
    @Bindable var model: RecordingReviewModel

    var body: some View {
        VStack(spacing: 0) {
            RecordingReviewToolbar(model: model)
            Divider()
            ZStack {
                Color.black
                PlayerSurface(player: model.player, edit: model.edit, isCropping: model.isCropping) { pixel in
                    model.apply { $0.setCrop(pixel) }
                }
                previewMessage
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ReviewTimelineBar(model: model)
            Divider()
            ReviewBottomBar(model: model)
        }
        .tint(Theme.accent)
        .sheet(isPresented: $model.isExporting) {
            ExportProgressSheet(model: model)
        }
    }

    @ViewBuilder
    private var previewMessage: some View {
        if model.edit.isEmpty {
            overlayText("Đã xoá hết các đoạn — hoàn tác (⌘Z) để khôi phục", symbol: "scissors")
        } else if let error = model.previewError {
            overlayText("Không phát được bản xem trước: \(error)", symbol: "exclamationmark.triangle.fill")
        }
    }

    private func overlayText(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
    }
}

/// `AVPlayerView` không có điều khiển riêng — điều khiển nằm ở thanh công cụ. Lớp crop nằm trong
/// `contentOverlayView`, căn theo vùng hình thật.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let edit: RecordingEdit
    let isCropping: Bool
    let onCommitCrop: (CGRect) -> Void

    final class Coordinator {
        let overlay = VideoCropOverlay()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        context.coordinator.overlay.attach(to: view)
        return view
    }

    /// Gỡ lớp crop và player trước khi `AVPlayerView` bị giải phóng (đóng cửa sổ).
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.overlay.removeFromSuperview()
        view.player = nil
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        let overlay = context.coordinator.overlay
        overlay.edit = edit
        overlay.isCropping = isCropping
        overlay.onCommit = onCommitCrop
    }
}

// MARK: - Thanh công cụ

private struct RecordingReviewToolbar: View {
    let model: RecordingReviewModel

    var body: some View {
        HStack(spacing: 6) {
            Button(action: model.togglePlay) {
                Label(model.isPlaying ? "Dừng" : "Phát", systemImage: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(minWidth: 52)
            }
            .help(model.isPlaying ? "Dừng (Space)" : "Phát (Space)")
            .disabled(model.previewDuration <= 0)

            Divider().frame(height: 18)

            Button(action: model.splitAtPlayhead) {
                Label("Chia", systemImage: "scissors")
            }
            .help("Chia đoạn tại đầu phát (S)")
            .disabled(model.edit.segmentIndex(at: model.playheadSource) == nil)

            Button(action: model.toggleRemoveTarget) {
                Label(model.isTargetRemoved ? "Khôi phục đoạn" : "Xoá đoạn",
                      systemImage: model.isTargetRemoved ? "arrow.uturn.backward" : "trash")
            }
            .help("Xoá đoạn đang chọn, hoặc đoạn dưới đầu phát (⌫)")
            .disabled(model.targetSegment == nil)

            speedMenu

            Divider().frame(height: 18)

            Toggle(isOn: Bindable(model).isCropping) {
                Label("Crop", systemImage: "crop")
            }
            .toggleStyle(.button)
            .help("Chọn vùng giữ lại trên hình")

            Button("Bỏ crop", systemImage: "arrow.up.left.and.arrow.down.right", action: model.removeCrop)
                .help("Về nguyên khung hình")
                .disabled(model.edit.crop == nil)

            Spacer(minLength: 12)

            Button(action: model.undo) { Image(systemName: "arrow.uturn.backward") }
                .help("Hoàn tác (⌘Z)")
                .disabled(!model.canUndo)
            Button(action: model.redo) { Image(systemName: "arrow.uturn.forward") }
                .help("Làm lại (⇧⌘Z)")
                .disabled(!model.canRedo)
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var speedMenu: some View {
        Menu {
            ForEach(PlaybackSpeed.allCases, id: \.self) { speed in
                Button {
                    model.setTargetSpeed(speed)
                } label: {
                    if model.targetSegmentSpeed == speed {
                        Label(speed.title, systemImage: "checkmark")
                    } else {
                        Text(speed.title)
                    }
                }
            }
        } label: {
            Label("Tốc độ \(model.targetSegmentSpeed?.title ?? "")", systemImage: "gauge.with.dots.needle.67percent")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Tốc độ của đoạn đang chọn, hoặc đoạn dưới đầu phát")
        .disabled(model.targetSegment == nil)
    }
}

// MARK: - Thanh thời gian

/// Vị trí phát / thời lượng bản xem trước ở hai bên thanh thời gian (trục bản thô).
private struct ReviewTimelineBar: View {
    let model: RecordingReviewModel

    var body: some View {
        HStack(spacing: 8) {
            Text(RecordingHUDModel.format(model.playheadOutput))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("Vị trí phát trên video đã sửa")
            RecordingTimelineView(model: model)
            Text(RecordingHUDModel.format(model.previewDuration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("Thời lượng video đã sửa")
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

// MARK: - Thanh dưới

private struct ReviewBottomBar: View {
    @Bindable var model: RecordingReviewModel

    var body: some View {
        HStack(spacing: 12) {
            Label("Thời lượng: \(RecordingHUDModel.format(model.edit.outputDuration))", systemImage: "clock")
                .monospacedDigit()
            if model.isGifTooLong {
                Label("GIF tối đa \(Int(GifPlan.maxDuration)) giây — hãy cắt ngắn hoặc chọn MP4",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 12)
            Picker("Định dạng", selection: $model.format) {
                ForEach(VideoFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isExporting)
            Button {
                model.onSave?()
            } label: {
                Label("Lưu", systemImage: "square.and.arrow.down").frame(minWidth: 60)
            }
            .buttonStyle(.borderedProminent)
            .help("Lưu video (⌘S)")
            .disabled(!model.canSave)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Tiến độ xuất

private struct ExportProgressSheet: View {
    let model: RecordingReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Đang lưu video \(model.format.title)…")
                .font(.headline)
            ProgressView(value: min(max(model.exportProgress, 0), 1))
            HStack {
                Text("\(Int((model.exportProgress * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Huỷ", role: .cancel) { model.onCancelExport?() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .interactiveDismissDisabled()
    }
}
