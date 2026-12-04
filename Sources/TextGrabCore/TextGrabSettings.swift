import Foundation

public struct TextGrabSettings: Codable, Equatable, Sendable {
    public var hotkeyEnabled = true
    public var hotkey = "ctrl+opt+t"
    /// Keep the text's line breaks. Off: each paragraph becomes one line.
    public var keepLineBreaks = true
    /// Also read QR codes and barcodes in the box.
    public var readCodes = true
    /// The macOS build on which Apple's newest text model misbehaved (see VisionRecognizer).
    /// Text Grab uses the older model there, and tries the newest again after a macOS update.
    public var newestModelTroubleOnBuild: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TextGrabSettings()
        hotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .hotkeyEnabled) ?? d.hotkeyEnabled
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        keepLineBreaks = try c.decodeIfPresent(Bool.self, forKey: .keepLineBreaks) ?? d.keepLineBreaks
        readCodes = try c.decodeIfPresent(Bool.self, forKey: .readCodes) ?? d.readCodes
        newestModelTroubleOnBuild = try? c.decodeIfPresent(String.self, forKey: .newestModelTroubleOnBuild)
    }
}
