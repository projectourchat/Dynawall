// Dynawall · by Neoblizz7x
import AVFoundation

/// Foreground videos carry their own transparency (an alpha matte made in Mask Studio, stored as HEVC with alpha or
/// ProRes 4444). Dynawall does not key colours or filter frames: AVPlayerLayer hands the decoded frames, alpha
/// included, straight to the window server, which blends them over the desktop on the GPU.
enum VideoAlpha {
    /// true = the video track has an alpha channel, false = it doesn't, nil = no video track.
    static func hasAlpha(_ url: URL) -> Bool? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        if track.hasMediaCharacteristic(.containsAlphaChannel) { return true }
        for d in track.formatDescriptions {
            let fd = d as! CMFormatDescription
            if CMFormatDescriptionGetMediaSubType(fd) == kCMVideoCodecType_HEVCWithAlpha { return true }
            if let ext = CMFormatDescriptionGetExtension(fd, extensionKey: "ContainsAlphaChannel" as CFString),
               (ext as? NSNumber)?.boolValue == true { return true }
            // ProRes 4444 usually doesn't set the flag; its depth is 32 when it carries alpha
            if let n = CMFormatDescriptionGetExtension(fd, extensionKey: "Depth" as CFString) as? NSNumber, n.intValue == 32 { return true }
        }
        return false
    }
}
