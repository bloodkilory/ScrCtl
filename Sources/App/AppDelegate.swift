import AppKit
import CoreGraphics
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let shortcutManager = ShortcutManager()
    private let permissionManager = PermissionManager()
    private let launchManager = LaunchAtLoginManager()

    private let freezeEngine = ScreenFreezeEngine()
    private let pinController = PinnedImageWindowController()
    private let editorController = ScreenshotEditorWindowController()
    private let toastHUD = ToastHUDController()

    private var freezeOverlay: FreezeCaptureOverlayController!
    private var scrollCoordinator: ScrollCaptureCoordinator?
    private var recordingCoordinator: ScreenRecordingCoordinator?
    private var statusBar: StatusBarController?
    private var onboardingController: OnboardingWindowController?
    private var settingsController: SettingsWindowController?

    private var hasFinishedLaunching = false
    private var pendingOpenURLs: [URL] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        // Keep app strictly as an accessory / status bar agent without stealing focus on launch
        NSApp.setActivationPolicy(.accessory)

        freezeOverlay = FreezeCaptureOverlayController(shortcutManager: shortcutManager)
        scrollCoordinator = ScrollCaptureCoordinator(shortcutManager: shortcutManager)
        recordingCoordinator = ScreenRecordingCoordinator(shortcutManager: shortcutManager)

        statusBar = StatusBarController(
            settings: settings,
            launchManager: launchManager,
            onTriggerAction: { [weak self] action in
                self?.trigger(action)
            },
            onOpenImageFiles: { [weak self] in
                self?.openImageFilesWithPanel()
            },
            onStopRecording: { [weak self] in
                self?.recordingCoordinator?.stopRecording()
            },
            onDiscardRecording: { [weak self] in
                self?.recordingCoordinator?.discardRecording()
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onOpenPermissions: { [weak self] in
                self?.openOnboarding()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        registerConfiguredHotkeys()
        hasFinishedLaunching = true

        let launchedWithFiles = !pendingOpenURLs.isEmpty
        if launchedWithFiles {
            let queued = pendingOpenURLs
            pendingOpenURLs.removeAll()
            openImageURLs(queued)
        }

        permissionManager.refresh()
        if !launchedWithFiles && (!settings.hasCompletedOnboarding || !permissionManager.hasEssentialPermissions) {
            openOnboarding()
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if !hasFinishedLaunching {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        openImageURLs(urls)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        shortcutManager.unregisterSessionKeys()
        shortcutManager.unregisterAllActions()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func registerConfiguredHotkeys() {
        shortcutManager.registerActions(settings.shortcuts) { [weak self] action in
            self?.trigger(action)
        }
        statusBar?.rebuildMenu()
    }

    public func trigger(_ action: CaptureAction) {
        // Guard against starting overlapping capture sessions
        if freezeOverlay.isActive || (scrollCoordinator?.isActive ?? false) {
            return
        }
        if let rec = recordingCoordinator, rec.isRecording || rec.isSelecting {
            toastHUD.show(title: "正在录屏中", subtitle: "按 Enter 保存停止，按 Esc 取消录屏", tone: .warning)
            return
        }

        permissionManager.refreshScreenRecordingOnly()
        if !permissionManager.hasEssentialPermissions {
            toastHUD.show(
                title: "缺少屏幕录制权限",
                subtitle: "请在权限向导中开启 ScrCtl",
                tone: .warning,
                actionTitle: "去授权"
            ) { [weak self] in
                self?.openOnboarding()
            }
            openOnboarding()
            return
        }

        switch action {
        case .regionScreenshot:
            startFrozenScreenshot(mode: .region)
        case .windowScreenshot:
            startFrozenScreenshot(mode: .window)
        case .regionRecording:
            startRecording(mode: .region)
        case .windowRecording:
            startRecording(mode: .window)
        }
    }

    private func startFrozenScreenshot(mode: FreezeCaptureOverlayController.Mode) {
        Task {
            do {
                let session = try await freezeEngine.captureAllDisplays(prewarmWindowCapture: mode == .window)
                freezeOverlay.present(
                    session: session,
                    mode: mode,
                    onCompleteCopy: { [weak self] image in
                        self?.freezeEngine.clearPrefetchedContent()
                        self?.copyImageSilently(image)
                    },
                    onCompleteSave: { [weak self] image in
                        self?.freezeEngine.clearPrefetchedContent()
                        self?.saveImageWithPanel(image)
                    },
                    onCompletePin: { [weak self] image, appKitRect in
                        self?.freezeEngine.clearPrefetchedContent()
                        self?.pinImage(image, atAppKitRect: appKitRect)
                    },
                    onStartScroll: { [weak self] request in
                        self?.freezeEngine.clearPrefetchedContent()
                        self?.startScrollCapture(request: request)
                    },
                    onCancel: { [weak self] in
                        self?.freezeEngine.clearPrefetchedContent()
                    },
                    onCopyText: { [weak self] text, isAll in
                        let trimmed = text.replacingOccurrences(of: "\n", with: " ")
                        let preview = trimmed.count > 26 ? String(trimmed.prefix(26)) + "…" : trimmed
                        let overlayTopLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
                        self?.toastHUD.show(
                            title: isAll ? "已复制全部识别文字" : "已复制选中文字",
                            subtitle: "\(text.count) 字 · \(preview)",
                            tone: .success,
                            duration: 2.0,
                            level: overlayTopLevel
                        )
                    },
                    captureWindowImage: { [weak self] win, scale in
                        await self?.freezeEngine.captureWindowImage(windowInfo: win, scaleFactor: scale)
                    }
                )
            } catch {
                freezeEngine.clearPrefetchedContent()
                toastHUD.show(title: "截屏启动失败", subtitle: error.localizedDescription, tone: .error)
            }
        }
    }

    private func startScrollCapture(request: FreezeCaptureOverlayController.ScrollLaunchRequest) {
        scrollCoordinator?.start(
            request: request,
            onComplete: { [weak self] stitchedImage in
                self?.openEditor(with: stitchedImage, title: "滚动长图编辑")
            },
            onCancel: {},
            onError: { [weak self] message in
                self?.toastHUD.show(title: "滚动截图提示", subtitle: message, tone: .error)
            }
        )
    }

    private func startRecording(mode: RecordingOverlayController.Mode) {
        recordingCoordinator?.beginSelection(
            mode: mode,
            settings: settings,
            onStateChanged: { [weak self] isRecording, elapsed in
                self?.statusBar?.updateRecordingState(isRecording: isRecording, elapsedSeconds: elapsed)
            },
            onProcessingGIF: { [weak self] in
                self?.toastHUD.show(
                    title: "正在生成 GIF 动图…",
                    subtitle: "合并静止帧并压缩体积",
                    tone: .warning,
                    duration: 8.0
                )
            },
            onComplete: { [weak self] result in
                guard let self else { return }
                ClipboardService.copyFileURL(result.url)
                let sizeLabel = FileSaveService.formattedFileSize(at: result.url)
                let mins = result.durationSeconds / 60
                let secs = result.durationSeconds % 60
                let durStr = String(format: "%02d:%02d", mins, secs)

                let title: String
                let tone: ToastHUDController.Tone
                if result.actualFormat == .gif {
                    title = "GIF 已复制到剪贴板"
                    tone = .success
                } else if result.fellBackToMP4 {
                    title = "已超 \(result.gifMaxDurationSeconds)s，自动改存 MP4 并复制"
                    tone = .warning
                } else {
                    title = "录屏已复制到剪贴板"
                    tone = .success
                }

                self.toastHUD.show(
                    title: title,
                    subtitle: "\(durStr) · \(sizeLabel) · 可直接粘贴发送",
                    tone: tone,
                    actionTitle: "显示文件",
                    duration: 3.4
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                }
            },
            onDiscarded: { [weak self] in
                self?.toastHUD.show(
                    title: "已取消录屏",
                    subtitle: "未保存视频",
                    tone: .warning,
                    duration: 1.8
                )
            },
            onCancel: {},
            onError: { [weak self] message in
                self?.toastHUD.show(title: "录屏失败", subtitle: message, tone: .error)
            }
        )
    }

    private func openEditor(with image: CGImage, title: String) {
        editorController.present(
            image: image,
            title: title,
            onCompleteCopy: { [weak self] finalImage in
                self?.copyImageSilently(finalImage)
            },
            onCompleteSave: { [weak self] finalImage in
                self?.saveImageWithPanelReturningURL(finalImage)
            },
            onCompletePin: { [weak self] finalImage, rect in
                self?.pinImage(finalImage, atAppKitRect: rect)
            },
            onRequestOpenFiles: { [weak self] in
                self?.openImageFilesWithPanel()
            },
            onDropImageURLs: { [weak self] urls in
                self?.openImageURLs(urls)
            },
            onShowToast: { [weak self] title, subtitle, tone, actionTitle, action in
                self?.toastHUD.show(
                    title: title,
                    subtitle: subtitle,
                    tone: tone,
                    actionTitle: actionTitle,
                    onAction: action
                )
            }
        )
    }

    public func openImageFilesWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ImageFileService.supportedContentTypes
        panel.title = "打开图片进行编辑"
        panel.prompt = "打开"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        openImageURLs(panel.urls)
    }

    public func openImageURLs(_ urls: [URL]) {
        var failedMessages: [String] = []
        for url in urls {
            do {
                let loaded = try ImageFileService.loadImage(from: url)
                editorController.openFile(
                    loaded,
                    onCompleteCopy: { [weak self] finalImage in
                        self?.copyImageSilently(finalImage)
                    },
                    onCompletePin: { [weak self] finalImage, rect in
                        self?.pinImage(finalImage, atAppKitRect: rect)
                    },
                    onRequestOpenFiles: { [weak self] in
                        self?.openImageFilesWithPanel()
                    },
                    onDropImageURLs: { [weak self] droppedURLs in
                        self?.openImageURLs(droppedURLs)
                    },
                    onShowToast: { [weak self] title, subtitle, tone, actionTitle, action in
                        self?.toastHUD.show(
                            title: title,
                            subtitle: subtitle,
                            tone: tone,
                            actionTitle: actionTitle,
                            onAction: action
                        )
                    }
                )
            } catch {
                failedMessages.append(error.localizedDescription)
            }
        }

        if let firstError = failedMessages.first {
            let subtitle = failedMessages.count > 1
                ? "\(firstError)（共 \(failedMessages.count) 个文件无法打开）"
                : firstError
            toastHUD.show(title: "无法打开图片", subtitle: subtitle, tone: .error, duration: 3.4)
        }
    }

    private func pinImage(_ image: CGImage, atAppKitRect rect: CGRect) {
        pinController.pin(
            image: image,
            atAppKitRect: rect,
            onEdit: { [weak self] img in
                self?.openEditor(with: img, title: "贴图编辑")
            },
            onSave: { [weak self] img in
                self?.saveImageWithPanel(img)
            },
            onCopy: { [weak self] img in
                self?.copyImageSilently(img)
            },
            onCopyText: { [weak self] text, isAll in
                let trimmed = text.replacingOccurrences(of: "\n", with: " ")
                let preview = trimmed.count > 26 ? String(trimmed.prefix(26)) + "…" : trimmed
                self?.toastHUD.show(
                    title: isAll ? "已复制全部识别文字" : "已复制选中文字",
                    subtitle: "\(text.count) 字 · \(preview)",
                    tone: .success,
                    duration: 2.0
                )
            }
        )
    }

    private func copyImageSilently(_ image: CGImage) {
        ClipboardService.copyImage(image)
        toastHUD.show(
            title: "截图已复制到剪贴板",
            subtitle: "\(image.width) × \(image.height) px",
            tone: .success,
            duration: 2.0
        )
    }

    private func saveImageWithPanel(_ image: CGImage) {
        _ = saveImageWithPanelReturningURL(image)
    }

    @discardableResult
    private func saveImageWithPanelReturningURL(_ image: CGImage) -> URL? {
        if let url = FileSaveService.saveImageWithPanel(image, defaultDirectory: settings.screenshotDirectoryURL) {
            toastHUD.show(
                title: "图片已保存",
                subtitle: url.lastPathComponent,
                tone: .success,
                actionTitle: "访达显示"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            return url
        }
        return nil
    }

    private func openOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(
                permissionManager: permissionManager,
                launchManager: launchManager,
                onComplete: { [weak self] in
                    self?.settings.hasCompletedOnboarding = true
                }
            )
        }
        onboardingController?.present()
    }

    private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                settings: settings,
                shortcutManager: shortcutManager,
                permissionManager: permissionManager,
                launchManager: launchManager,
                onShortcutsUpdated: { [weak self] in
                    self?.registerConfiguredHotkeys()
                },
                onOpenOnboarding: { [weak self] in
                    self?.openOnboarding()
                }
            )
        }
        settingsController?.present()
    }
}
