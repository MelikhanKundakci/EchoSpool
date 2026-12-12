import ArgmaxCore
import Combine
import Foundation
import WhisperKit

@MainActor
public final class EchoSpoolModelManager: ObservableObject {
    @Published public private(set) var installedModels: Set<WhisperModelPreset> = []
    @Published public private(set) var modelDiskSizes: [WhisperModelPreset: Int64] = [:]
    @Published public private(set) var downloadProgress: [WhisperModelPreset: Double] = [:]
    @Published public private(set) var activeDownloads: Set<WhisperModelPreset> = []
    @Published public private(set) var isDiarizationInstalled: Bool = false
    @Published public private(set) var diarizationDiskSizeBytes: Int64 = 0
    @Published public private(set) var lastError: String?

    public let modelsRootURL: URL
    public let diarizationRootURL: URL

    public init(modelsRootURL: URL? = nil) {
        let base = modelsRootURL ?? {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            return appSupport.appendingPathComponent("EchoSpool/Models", isDirectory: true)
        }()
        self.modelsRootURL = base
        self.diarizationRootURL = base.appendingPathComponent("Diarization", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: diarizationRootURL, withIntermediateDirectories: true)
        refreshInstalledState()
    }

    public func refreshInstalledState() {
        var installed: Set<WhisperModelPreset> = []
        var sizes: [WhisperModelPreset: Int64] = [:]

        for preset in WhisperModelPreset.allCases {
            if let folder = installedFolder(for: preset) {
                installed.insert(preset)
                sizes[preset] = directorySize(at: folder)
            }
        }

        installedModels = installed
        modelDiskSizes = sizes

        let diarSize = directorySize(at: diarizationRootURL)
        diarizationDiskSizeBytes = diarSize
        isDiarizationInstalled = diarSize > 10_000_000
    }

    /// Searches under `~/Library/Application Support/EchoSpool/Models` for a downloaded folder matching `preset`.
    public func installedFolder(for preset: WhisperModelPreset) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: modelsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            guard url.path != diarizationRootURL.path else {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true,
               url.lastPathComponent.localizedCaseInsensitiveContains(preset.variant),
               containsCompiledCoreMLModel(in: url)
            {
                return url
            }
        }
        return nil
    }

    public func diskSizeBytes(for preset: WhisperModelPreset) -> Int64? {
        modelDiskSizes[preset]
    }

    @discardableResult
    public func download(preset: WhisperModelPreset) async throws -> URL {
        guard !activeDownloads.contains(preset) else {
            if let existing = installedFolder(for: preset) { return existing }
            throw NSError(domain: "EchoSpoolModelManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Download already in progress."])
        }

        activeDownloads.insert(preset)
        downloadProgress[preset] = 0.01
        lastError = nil

        defer {
            activeDownloads.remove(preset)
            downloadProgress.removeValue(forKey: preset)
            refreshInstalledState()
        }

        do {
            let folderURL = try await WhisperKit.download(
                variant: preset.variant,
                downloadBase: modelsRootURL,
                useBackgroundSession: false
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.downloadProgress[preset] = min(1.0, max(0.0, progress.fractionCompleted))
                }
            }
            return folderURL
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func delete(preset: WhisperModelPreset) throws {
        if let folder = installedFolder(for: preset) {
            try FileManager.default.removeItem(at: folder)
        }
        refreshInstalledState()
    }

    public func deleteDiarizationModels() throws {
        if FileManager.default.fileExists(atPath: diarizationRootURL.path) {
            try FileManager.default.removeItem(at: diarizationRootURL)
        }
        try FileManager.default.createDirectory(at: diarizationRootURL, withIntermediateDirectories: true)
        refreshInstalledState()
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func containsCompiledCoreMLModel(in folder: URL) -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return contents.contains { $0.hasSuffix(".mlmodelc") }
    }

    private func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true
            else { continue }
            total += Int64(vals.fileSize ?? 0)
        }
        return total
    }
}
