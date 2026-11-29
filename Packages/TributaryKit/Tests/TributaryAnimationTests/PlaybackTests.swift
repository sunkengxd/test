import CoreGraphics
import Foundation
import Testing
@testable import TributaryAnimation

/// Paints each frame a different gray so frames can be told apart.
private final class CountingDecoder: FrameDecoder {
    let frameCount: Int
    let frameDuration = 1.0 / 30
    init(frames: Int) { frameCount = frames }

    func render(frame index: Int, into canvas: FrameCanvas) -> Bool {
        memset(canvas.data, Int32(index * 10 + 1), canvas.bytesPerRow * canvas.height)
        return true
    }
}

@MainActor
@Suite struct PlaybackTests {
    /// Advances until a frame is decoded (the background decoder fills frames asynchronously).
    private func step(_ animation: SharedAnimation) async -> SharedAnimation.Step {
        for _ in 0..<200 {
            let result = animation.advance(by: animation.frameDuration)
            if case .unchanged = result { try? await Task.sleep(for: .milliseconds(5)); continue }
            return result
        }
        return .unchanged
    }

    @Test func loopingAnimationsWrapAround() async throws {
        let animation = try #require(SharedAnimation(key: "loop", decoder: CountingDecoder(frames: 3), pixelWidth: 8, pixelHeight: 8))
        animation.prepareFirstFrame()
        animation.prefetch(after: 0)
        var indices: [Int] = []
        for _ in 0..<4 {
            if case .frame = await step(animation) { indices.append(animation.currentIndex) }
        }
        #expect(indices == [1, 2, 0, 1])
    }

    @Test func oneShotsStopOnTheirLastFrameAndReportFinished() async throws {
        let animation = try #require(SharedAnimation(key: "once", decoder: CountingDecoder(frames: 3), pixelWidth: 8,
                                                     pixelHeight: 8, loops: false))
        animation.prepareFirstFrame()
        animation.prefetch(after: 0)
        guard case .frame = await step(animation) else { Issue.record("expected frame 1"); return }
        guard case .frame = await step(animation) else { Issue.record("expected frame 2"); return }
        #expect(animation.currentIndex == 2)
        guard case .finished = await step(animation) else { Issue.record("expected finished"); return }
        #expect(animation.currentIndex == 2)
    }
}
