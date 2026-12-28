import CoreMedia
import ScreenCaptureKit

nonisolated extension CMSampleBuffer {
    var hasNewScreenFrame: Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete || status == .started
    }
}
