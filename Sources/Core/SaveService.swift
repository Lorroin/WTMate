import Foundation
import Photos
import UIKit

enum SaveError: LocalizedError {
    case permissionDenied
    case invalidImage
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "没有相册写入权限，请到「设置 → 隐私 → 照片」里允许本 App 添加照片"
        case .invalidImage:
            return "图片解码失败"
        case .failed(let s):
            return "保存失败：\(s)"
        }
    }
}

enum SaveService {

    // MARK: 权限

    static func requestPermission() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch current {
        case .authorized, .limited:
            return true
        case .denied, .restricted:
            return false
        default:
            break
        }
        return await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                cont.resume(returning: status == .authorized || status == .limited)
            }
        }
    }

    // MARK: 保存视频

    static func saveVideo(at fileURL: URL) async throws {
        guard await requestPermission() else { throw SaveError.permissionDenied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            }
        } catch {
            throw SaveError.failed(error.localizedDescription)
        }
    }

    // MARK: 保存图片

    static func saveImage(data: Data) async throws {
        guard await requestPermission() else { throw SaveError.permissionDenied }
        guard UIImage(data: data) != nil else { throw SaveError.invalidImage }
        do {
            // 原样写入，由系统嗅探实际格式，不做任何重编码
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
        } catch {
            throw SaveError.failed(error.localizedDescription)
        }
    }

    static func saveImage(at fileURL: URL) async throws {
        guard await requestPermission() else { throw SaveError.permissionDenied }
        do {
            // 首选：把原始文件直接写进相册，零转码零重压缩
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: fileURL, options: nil)
            }
        } catch {
            // 兜底：系统不接受该容器时，解码后用 PNG 无损写入。
            // 刻意不用 creationRequestForAsset(from:)——那条路会编成 JPEG，属于二次有损压缩。
            guard let image = UIImage(contentsOfFile: fileURL.path) else {
                throw SaveError.failed(error.localizedDescription)
            }
            guard let png = image.pngData() else {
                throw SaveError.failed(error.localizedDescription)
            }
            try await saveImageData(png)
        }
    }

    private static func saveImageData(_ data: Data) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = "public.png"
                request.addResource(with: .photo, data: data, options: options)
            }
        } catch {
            throw SaveError.failed(error.localizedDescription)
        }
    }

    static func saveImage(image: UIImage) async throws {
        guard await requestPermission() else { throw SaveError.permissionDenied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
        } catch {
            throw SaveError.failed(error.localizedDescription)
        }
    }

    /// 统一入口：先落本地，再按类型写相册
    static func save(asset: MediaAsset) async throws {
        let local = try await MediaDownloader.shared.download(asset)
        switch asset.kind {
        case .video:
            try await saveVideo(at: local)
        case .image:
            try await saveImage(at: local)
        case .audio:
            // 音频不进相册，保留在「文件」App 的 Downloads 里
            break
        }
    }
}
