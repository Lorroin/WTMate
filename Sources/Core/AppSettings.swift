import Foundation

/// 全局设置（UserDefaults 持久化）
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    private enum Key {
        static let endpoint = "parse_api_endpoint"
        static let autoSave = "auto_save_after_parse"
        static let keepAudio = "keep_audio_track"
        static let mobileUA = "force_mobile_ua"
    }

    @Published var endpoint: String {
        didSet { UserDefaults.standard.set(endpoint, forKey: Key.endpoint) }
    }

    @Published var autoSave: Bool {
        didSet { UserDefaults.standard.set(autoSave, forKey: Key.autoSave) }
    }

    @Published var keepAudioTrack: Bool {
        didSet { UserDefaults.standard.set(keepAudioTrack, forKey: Key.keepAudio) }
    }

    private init() {
        let d = UserDefaults.standard
        let raw = d.string(forKey: Key.endpoint) ?? ""
        endpoint = raw
        autoSave = d.bool(forKey: Key.autoSave)
        keepAudioTrack = d.object(forKey: Key.keepAudio) as? Bool ?? true
    }
}
