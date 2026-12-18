import AVFoundation

// Audio buffers are copied out of Core Audio and then handed from one task to the next
// without being shared, so passing them between tasks is safe.
extension AVAudioPCMBuffer: @retroactive @unchecked Sendable {}
