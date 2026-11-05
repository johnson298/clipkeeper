import CoreMedia

extension CMSampleBuffer {
    /// Bản sao của mẫu âm thanh LPCM (như SCStream giao, xen kênh hay không) bỏ đi phần dài `duration` ở đầu;
    /// PTS dời theo số frame bị bỏ. nil nếu không phải LPCM, không còn frame nào hoặc tạo mẫu mới thất bại.
    func droppingLeadingAudio(_ duration: CMTime) -> CMSampleBuffer? {
        guard let format = formatDescription,
              let description = format.audioStreamBasicDescription,
              description.mFormatID == kAudioFormatLinearPCM,
              description.mBytesPerFrame > 0, description.mSampleRate > 0 else { return nil }
        let dropped = Int((duration.seconds * description.mSampleRate).rounded(.up))
        let remaining = numSamples - dropped
        guard dropped > 0, remaining > 0 else { return dropped <= 0 ? self : nil }
        let start = presentationTimeStamp
            + CMTime(value: CMTimeValue(dropped), timescale: CMTimeScale(description.mSampleRate))
        let offset = dropped * Int(description.mBytesPerFrame)

        do {
            return try withAudioBufferList { source, _ -> CMSampleBuffer? in
                let trimmed = AudioBufferList.allocate(maximumBuffers: source.count)
                defer { free(trimmed.unsafeMutablePointer) }
                for (index, buffer) in source.enumerated() {
                    guard Int(buffer.mDataByteSize) > offset, let data = buffer.mData else { return nil }
                    trimmed[index] = AudioBuffer(mNumberChannels: buffer.mNumberChannels,
                                                 mDataByteSize: buffer.mDataByteSize - UInt32(offset),
                                                 mData: data + offset)
                }
                var result: CMSampleBuffer?
                guard CMAudioSampleBufferCreateWithPacketDescriptions(
                    allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                    makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                    sampleCount: remaining, presentationTimeStamp: start, packetDescriptions: nil,
                    sampleBufferOut: &result) == noErr,
                      let result,
                      // Sao chép dữ liệu sang block buffer mới — không giữ con trỏ vào mẫu gốc.
                      CMSampleBufferSetDataBufferFromAudioBufferList(
                          result, blockBufferAllocator: kCFAllocatorDefault,
                          blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0,
                          bufferList: trimmed.unsafePointer) == noErr else { return nil }
                return result
            }
        } catch {
            return nil
        }
    }
}
