import AVFoundation
import Foundation
import ImageIO

// MARK: - 系统适配器

/// 相机权限：把 `AVAuthorizationStatus` 映射为领域状态。
struct SystemCameraPermission: CameraPermissionProviding {

    var status: CameraPermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .unknown
        }
    }

    func request(_ completion: @escaping (CameraPermissionStatus) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            completion(granted ? .authorized : .denied)
        }
    }
}

/// 是否有可用相机：模拟器与部分 iPad 为 false。
struct SystemCameraAvailability: CameraAvailabilityProviding {

    var isCameraAvailable: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
            || AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
    }
}

/// 相机会话错误。
enum CameraSessionError: LocalizedError {

    case notConfigured
    case noImageData

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "相机未能就绪"
        case .noImageData:
            return "没有取到图像数据"
        }
    }
}

// MARK: - 会话控制

/// 相机会话：配置一次、串行启停、单张拍照。所有 `AVCaptureSession` 操作都在私有队列执行，
/// 回调统一回主线程交给状态机，避免阻塞主线程。
final class CameraSessionController: NSObject, ObservableObject {

    let session = AVCaptureSession()

    /// 会话被系统中断（来电、其他应用占用相机）。
    var onInterrupted: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?

    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.camcard.camera.session")
    private var isConfigured = false
    private var slot = CameraRequestSlot()
    // Accessed only by the main queue. Each subscription captures its own lifetime.
    private var epoch = 0
    private var observers: [NSObjectProtocol] = []
    private var endedObserver: NSObjectProtocol?
    var onFailure: ((String) -> Void)?
    var onReady: (() -> Void)?

    override init() {
        super.init()
        endedObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.onInterruptionEnded?() }
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let endedObserver { NotificationCenter.default.removeObserver(endedObserver) }
    }

    private func invalidateEvents() {
        epoch += 1
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    func start() {
        invalidateEvents()
        let ticket = epoch
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.epoch == ticket else { return }
                self.onInterrupted?()
            }
        })
        observers.append(center.addObserver(
            forName: .AVCaptureSessionRuntimeError, object: session, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.epoch == ticket else { return }
                self.onFailure?("相机会话异常，请重试或改用相册。")
            }
        })
        queue.async { [weak self] in
            guard let self else { return }
            let configured = self.configureIfNeeded()
            if configured && !self.session.isRunning { self.session.startRunning() }
            let ready = configured && self.session.isRunning
            DispatchQueue.main.async { [weak self] in
                guard let self, self.epoch == ticket else { return }
                if ready {
                    self.onReady?()
                } else {
                    self.onFailure?(configured ? "相机启动失败，请关闭占用相机的应用后重试。" : "无法配置相机，请检查权限或改用相册。")
                }
            }
        }
    }

    func stop() {
        invalidateEvents()
        queue.async { [self] in
            slot.abandon()
            if session.isRunning { session.stopRunning() }
        }
    }

    /// 拍一张。`generation` 由状态机发放，回调时原样带回用于丢弃迟到结果。
    func capture(generation: Int, completion: @escaping (Result<CardImageInput, Error>, Int) -> Void) {
        queue.async { [weak self] in
            let settings = AVCapturePhotoSettings()
            guard let self, self.isConfigured, self.session.isRunning,
                  let connection = self.photoOutput.connection(with: .video),
                  connection.isEnabled, connection.isActive,
                  self.slot.begin(id: settings.uniqueID, generation: generation, receive: completion) else {
                DispatchQueue.main.async {
                    completion(.failure(CameraSessionError.notConfigured), generation)
                }
                return
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configureIfNeeded() -> Bool {
        if isConfigured {
            return true
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            return false
        }
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            return false
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else {
            return false
        }
        session.addInput(input)
        guard session.canAddOutput(photoOutput) else {
            session.removeInput(input)
            return false
        }
        session.addOutput(photoOutput)
        isConfigured = true
        return true
    }
}

extension CameraSessionController: AVCapturePhotoCaptureDelegate {

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let requestID = photo.resolvedSettings.uniqueID

        let result: Result<CardImageInput, Error>
        if let error {
            result = .failure(error)
        } else if let data = photo.fileDataRepresentation() {
            let dimensions = photo.resolvedSettings.photoDimensions
            let orientation = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
            do {
                result = .success(
                    try CardImageInput(
                        source: .camera,
                        originalData: data,
                        pixelWidth: Int(dimensions.width),
                        pixelHeight: Int(dimensions.height),
                        orientation: orientation
                    )
                )
            } catch {
                result = .failure(error)
            }
        } else {
            result = .failure(CameraSessionError.noImageData)
        }

        queue.async { [weak self] in
            self?.slot.processed(id: requestID, image: result)
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let requestID = resolvedSettings.uniqueID
        queue.async { [weak self] in
            guard let deliver = self?.slot.finish(
                id: requestID, error: error, missing: CameraSessionError.noImageData
            ) else { return }
            DispatchQueue.main.async { deliver() }
        }
    }
}
