import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("RecordingEdit")
struct RecordingEditTests {
    private func fresh() -> RecordingEdit {
        RecordingEdit(sourceDuration: 10, videoSize: CGSize(width: 1920, height: 1080))
    }

    private func near(_ a: Double?, _ b: Double) -> Bool {
        guard let a else { return false }
        return abs(a - b) < 1e-9
    }

    @Test("bản mới giữ nguyên cả clip")
    func freshEditKeepsWholeClip() {
        let edit = fresh()
        #expect(edit.pieces == [ExportPiece(sourceStart: 0, sourceEnd: 10, speed: .normal)])
        #expect(near(edit.outputDuration, 10))
        #expect(edit.outputSize == CGSize(width: 1920, height: 1080))
    }

    @Test("split tạo hai đoạn và bỏ qua điểm quá gần ranh giới")
    func splitCreatesTwoSegments() {
        var edit = fresh()
        let didSplit = edit.split(at: 4)
        #expect(didSplit)
        #expect(edit.segments.map(\.start) == [0, 4])
        #expect(edit.segments.map(\.end) == [4, 10])
        let didSplitNearBoundary = edit.split(at: 4.02)
        #expect(didSplitNearBoundary == false)
    }

    @Test("xoá đoạn giữa thì bị bỏ qua khi xuất")
    func removingMiddleSegmentSkipsIt() {
        var edit = fresh()
        edit.split(at: 3)
        edit.split(at: 6)
        edit.setRemoved(true, segmentAt: 1)
        #expect(edit.pieces == [
            ExportPiece(sourceStart: 0, sourceEnd: 3, speed: .normal),
            ExportPiece(sourceStart: 6, sourceEnd: 10, speed: .normal),
        ])
        #expect(near(edit.outputDuration, 7))
        #expect(edit.outputTime(forSource: 4) == nil)
        #expect(near(edit.outputTime(forSource: 7), 4))
        #expect(near(edit.sourceTime(forOutput: 4), 7))
    }

    @Test("tốc độ gấp đôi rút ngắn đoạn một nửa")
    func doubleSpeedHalvesSegment() {
        var edit = fresh()
        edit.split(at: 5)
        edit.setSpeed(.double, segmentAt: 1)
        #expect(near(edit.outputDuration, 7.5))
        #expect(near(edit.outputTime(forSource: 9), 7))
    }

    @Test("trim cắt các mảnh và giữ độ dài tối thiểu")
    func trimClipsPieces() {
        var edit = fresh()
        edit.setTrim(start: 1, end: 8)
        #expect(edit.pieces == [ExportPiece(sourceStart: 1, sourceEnd: 8, speed: .normal)])
        edit.setTrim(start: 5, end: 5.01)
        #expect(edit.trimEnd - edit.trimStart >= RecordingEdit.minimumDuration - 1e-9)
    }

    @Test("xoá hết thì không còn gì để lưu")
    func removingEverythingLeavesNothingToSave() {
        var edit = fresh()
        edit.setRemoved(true, segmentAt: 0)
        #expect(edit.isEmpty)
        #expect(edit.pieces.isEmpty)
    }

    @Test("crop làm tròn về pixel chẵn và kẹp vào khung")
    func cropSnapsToEvenPixels() {
        var edit = fresh()
        edit.setCrop(CGRect(x: 10.6, y: 3.2, width: 101, height: 57))
        #expect(edit.crop == CGRect(x: 10, y: 3, width: 100, height: 56))
        #expect(edit.outputSize == CGSize(width: 100, height: 56))

        edit.setCrop(CGRect(x: -50, y: 0, width: 100, height: 100))
        #expect(edit.crop?.minX == 0)
        #expect(edit.crop?.width == 50)

        edit.setCrop(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(edit.crop == nil)

        edit.setCrop(CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(edit.crop == nil)
        #expect(edit.outputSize == CGSize(width: 1920, height: 1080))
    }

    @Test("trim tối thiểu không bị coi là rỗng")
    func minimumTrimIsNotEmpty() {
        var edit = fresh()
        edit.setTrim(start: 5, end: 5.01)
        #expect(edit.isEmpty == false)
    }

    @Test("đoạn mới thừa hưởng trạng thái xoá và tốc độ")
    func splitInheritsState() {
        var edit = fresh()
        edit.setSpeed(.quadruple, segmentAt: 0)
        edit.setRemoved(true, segmentAt: 0)
        edit.split(at: 4)
        #expect(edit.segments.count == 2)
        #expect(edit.segments.allSatisfy { $0.isRemoved && $0.speed == .quadruple })
    }

    @Test("split bị từ chối ngoài vùng trim và ở cuối clip")
    func splitRejectedOutsideTrimAndAtEnd() {
        var edit = fresh()
        edit.setTrim(start: 2, end: 8)
        let before = edit.split(at: 1)
        let after = edit.split(at: 9)
        let atEnd = edit.split(at: 10)
        #expect(before == false)
        #expect(after == false)
        #expect(atEnd == false)
        #expect(edit.segments.count == 1)
    }

    @Test("sourceTime(forOutput:) kẹp ở cuối và đúng tại ranh giới mảnh")
    func sourceTimeBeyondEndAndAtBoundary() {
        var edit = fresh()
        edit.split(at: 3)
        edit.split(at: 6)
        edit.setRemoved(true, segmentAt: 1)
        #expect(near(edit.sourceTime(forOutput: 100), 10))
        #expect(near(edit.sourceTime(forOutput: 3), 6))
        #expect(near(edit.sourceTime(forOutput: -1), 0))
    }

    @Test("outputTime tại ranh giới đoạn bị xoá")
    func outputTimeAtRemovedBoundary() {
        var edit = fresh()
        edit.split(at: 3)
        edit.split(at: 6)
        edit.setRemoved(true, segmentAt: 1)
        #expect(near(edit.outputTime(forSource: 3 - 1e-6), 3 - 1e-6))
        #expect(edit.outputTime(forSource: 3) == nil)
        #expect(near(edit.outputTime(forSource: 6), 3))
    }

    @Test("nearestOutputTime: mốc bị xoá/cắt nhảy tới phần giữ lại kế tiếp")
    func nearestOutputTimeSnapsForward() {
        var edit = fresh()
        edit.split(at: 3)
        edit.split(at: 6)
        edit.setRemoved(true, segmentAt: 1)
        edit.setTrim(start: 1, end: 9)
        #expect(near(edit.nearestOutputTime(forSource: 2), 1))
        #expect(near(edit.nearestOutputTime(forSource: 4), 2))
        #expect(near(edit.nearestOutputTime(forSource: 0.5), 0))
        #expect(near(edit.nearestOutputTime(forSource: 9.5), edit.outputDuration))
    }

    @Test("nearestOutputTime: bản rỗng về 0")
    func nearestOutputTimeOnEmptyEdit() {
        var edit = fresh()
        edit.setRemoved(true, segmentAt: 0)
        #expect(edit.nearestOutputTime(forSource: 5) == 0)
    }
}
