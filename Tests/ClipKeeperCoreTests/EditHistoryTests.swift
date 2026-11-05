import Testing
@testable import ClipKeeperCore

@Suite("EditHistory")
struct EditHistoryTests {
    @Test("mới tạo không hoàn tác / làm lại được")
    func freshHistoryHasNothingToUndo() {
        var history = EditHistory(1)
        #expect(!history.canUndo)
        #expect(!history.canRedo)
        let didUndo = history.undo()
        let didRedo = history.redo()
        #expect(!didUndo && !didRedo)
        #expect(history.current == 1)
    }

    @Test("record rồi undo / redo đi qua lại các giá trị")
    func undoRedoWalksThroughValues() {
        var history = EditHistory(1)
        history.record(2)
        history.record(3)
        history.undo()
        #expect(history.current == 2)
        history.undo()
        #expect(history.current == 1)
        #expect(!history.canUndo)
        history.redo()
        #expect(history.current == 2)
        history.redo()
        #expect(history.current == 3)
        #expect(!history.canRedo)
    }

    @Test("giá trị không đổi thì không ghi")
    func unchangedValueIsNotRecorded() {
        var history = EditHistory(1)
        let didRecord = history.record(1)
        #expect(!didRecord)
        #expect(!history.canUndo)
    }

    @Test("ghi mới xoá nhánh làm lại")
    func recordClearsRedo() {
        var history = EditHistory(1)
        history.record(2)
        history.undo()
        #expect(history.canRedo)
        history.record(5)
        #expect(!history.canRedo)
        history.undo()
        #expect(history.current == 1)
    }

    @Test("ghi trùng giá trị khi đang có nhánh làm lại thì giữ nguyên nhánh")
    func noOpRecordKeepsRedo() {
        var history = EditHistory(1)
        history.record(2)
        history.undo()
        history.record(1)
        #expect(history.canRedo)
    }

    @Test("vượt giới hạn thì bỏ bước cũ nhất")
    func limitDropsOldestSteps() {
        var history = EditHistory(0, limit: 3)
        for value in 1...5 { history.record(value) }
        var undone = 0
        while history.undo() { undone += 1 }
        #expect(undone == 3)
        #expect(history.current == 2)
    }

    @Test("dùng được với RecordingEdit")
    func worksWithRecordingEdit() {
        let original = RecordingEdit(sourceDuration: 10, videoSize: .init(width: 100, height: 100))
        var history = EditHistory(original)
        var split = original
        split.split(at: 4)
        history.record(split)
        #expect(history.current.segments.count == 2)
        history.undo()
        #expect(history.current == original)
    }
}
