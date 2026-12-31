import UIKit
import UniformTypeIdentifiers

final class MainViewController: UIViewController, TinydroidEngineDelegate, UIDocumentPickerDelegate {
    let embedded = Bundle.main.url(forResource: "Guest", withExtension: "apk")
    var fullscreen = false
    private let loading = UIActivityIndicatorView(style: .large)
    private let resume = UIButton(type: .system)
    private let cover = UIView()
    var windowConstraints: [NSLayoutConstraint] = []
    var fullConstraints: [NSLayoutConstraint] = []
    let meter = UILabel()
    let hint = UILabel()
    var meterTimer: Timer?
    override var prefersStatusBarHidden: Bool { fullscreen }
    override var prefersHomeIndicatorAutoHidden: Bool { fullscreen }
    let screenView = AndroidScreenView()
    let statusLabel = UILabel()
    let navBar = UIStackView()
    private var devices:DeviceBridge?
    func beginDevices(_ session:UUID) {
        devices?.reset()
        devices = DeviceBridge(self,session)
    }
    func deviceRequest(_ command:String, session:UUID) {
        if devices?.session == session { devices?.receive(command) }
    }
    func endDevices(_ session:UUID) {
        if devices?.session == session { devices?.reset(); devices = nil }
    }
    var engine: TinydroidEngine?
    private var logLines: [String] = []
    private var networkEnabled = !UserDefaults.standard.bool(forKey: "td.offline")
    private var lastFailure: String?

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1.0)
        setupUI()
        setupPresentation()
        if embedded != nil {
            setFullscreen(true)
            hint.isHidden = true
            setupCover()
        }
        bootEngine()
        NotificationCenter.default.addObserver(self, selector: #selector(suspendGuest), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeGuest), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        engine?.releaseMemory()
    }

    @objc private func suspendGuest() {
        if devices?.central != nil { devices?.disable() }
        screenView.cancelContacts()
        engine?.setBackground(true)
    }
    @objc private func resumeGuest() { engine?.setBackground(false) }

    private func setupUI() {
        statusLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = UIColor(white: 0.78, alpha: 1.0)
        statusLabel.text = "Запуск Tinydroid…"
        statusLabel.adjustsFontSizeToFitWidth = true
        statusLabel.minimumScaleFactor = 0.7
        statusLabel.textAlignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        screenView.translatesAutoresizingMaskIntoConstraints = false
        screenView.layer.cornerRadius = 14
        screenView.clipsToBounds = true
        screenView.onTouch = { [weak self] slot, action, x, y in
            self?.engine?.enableAudioIfNeeded()
            self?.engine?.sendTouch(slot: slot, action: action, x: x, y: y)
        }
        screenView.onText = { [weak self] text in
            self?.engine?.sendText(text)
        }
        screenView.onKey = { [weak self] action, code in
            self?.engine?.sendKey(action: action, code: code)
        }

        navBar.axis = .horizontal
        navBar.distribution = .fillEqually
        navBar.spacing = 8
        navBar.translatesAutoresizingMaskIntoConstraints = false

        navBar.addArrangedSubview(makeNavButton(symbol: "chevron.left", title: "Назад", action: #selector(tapBack)))
        navBar.addArrangedSubview(makeNavButton(symbol: embedded == nil ? "circle" : "arrow.clockwise", title: embedded == nil ? "Домой" : "Заново", action: #selector(tapHome)))
        navBar.addArrangedSubview(makeNavButton(symbol: "keyboard", title: "Ввод", action: #selector(tapKeyboard)))
        if embedded == nil {
            navBar.addArrangedSubview(makeNavButton(symbol: "plus.app", title: "APK", action: #selector(tapOpenAPK)))
        }
        navBar.addArrangedSubview(makeNavButton(symbol: "gearshape", title: "Ещё", action: #selector(tapLogs)))

        view.addSubview(statusLabel)
        view.addSubview(screenView)
        view.addSubview(navBar)

        let safe = view.safeAreaLayoutGuide
        windowConstraints = [
            screenView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 6),
            screenView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 8),
            screenView.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -8),
            screenView.bottomAnchor.constraint(equalTo: navBar.topAnchor, constant: -8),

        ]
        fullConstraints = [
            screenView.topAnchor.constraint(equalTo: view.topAnchor),
            screenView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            screenView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            screenView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ]
        NSLayoutConstraint.activate(windowConstraints + [
            statusLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            statusLabel.heightAnchor.constraint(equalToConstant: 20),

            navBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            navBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            navBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -6),
            navBar.heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    private func makeNavButton(symbol: String, title: String, action: Selector) -> UIButton {
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = UIColor(white: 0.14, alpha: 1.0)
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .medium
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 2, bottom: 3, trailing: 2)
        cfg.image = UIImage(systemName: symbol)
        cfg.imagePlacement = .top
        cfg.imagePadding = 2
        cfg.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 10, weight: .semibold)]))
        let btn = UIButton(configuration: cfg)
        btn.addTarget(self, action: action, for: .touchUpInside)
        return btn
    }

    private func setupCover() {
        cover.backgroundColor = UIColor(red: 0.04, green: 0.07, blue: 0.12, alpha: 1)
        cover.translatesAutoresizingMaskIntoConstraints = false
        let title = UILabel()
        title.text = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        title.font = .systemFont(ofSize: 24, weight: .bold)
        title.textColor = .white
        title.adjustsFontSizeToFitWidth = true
        let note = UILabel()
        note.text = "TINYDROID  /  SOLO"
        note.textColor = UIColor(red: 0.44, green: 0.92, blue: 0.77, alpha: 1)
        note.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        loading.color = note.textColor
        resume.configuration = .filled()
        resume.setTitle("Открыть заново", for: .normal)
        resume.addTarget(self, action: #selector(tapHome), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [note,title,loading,resume])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(cover, aboveSubview: screenView)
        cover.addSubview(stack)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: screenView.topAnchor),
            cover.bottomAnchor.constraint(equalTo: screenView.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: screenView.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: screenView.trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: cover.widthAnchor, constant: -36)
        ])
        showLoading()
    }

    private func showLoading() {
        cover.isHidden = false
        resume.isHidden = true
        loading.startAnimating()
    }

    func guestStopped(_ message: String) {
        devices?.reset(); devices = nil
        screenView.resignFirstResponder()
        setFullscreen(false)
        loading.stopAnimating()
        resume.isHidden = false
        cover.isHidden = false
        statusLabel.text = message
    }

    private func bootEngine() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dataDir = docs.appendingPathComponent("tinydroid_data", isDirectory: true)
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)

        let bundledImage = Bundle.main.bundleURL.appendingPathComponent("image", isDirectory: true)
        let docsImage = docs.appendingPathComponent("image", isDirectory: true)
        let sysDir: URL
        if fm.fileExists(atPath: bundledImage.appendingPathComponent("system/framework/tinydroid.dex").path) {
            sysDir = bundledImage
        } else if fm.fileExists(atPath: docsImage.appendingPathComponent("system/framework/tinydroid.dex").path) {
            sysDir = docsImage
        } else {
            statusLabel.text = "Missing Android 11 image/ folder"
            return
        }

        let eng = TinydroidEngine(
            sysDir: sysDir.path,
            dataDir: dataDir.path,
            width: 720,
            height: 1280,
            netEnabled: networkEnabled
        )
        eng.delegate = self
        self.engine = eng
        eng.start(embedded: embedded)
    }

    @objc func tapBack() {
        engine?.sendKey(action: 0, code: 4)
        engine?.sendKey(action: 1, code: 4)
    }

    @objc func tapHome() {
        if let url = embedded {
            showLoading()
            setFullscreen(true)
            hint.isHidden = true
            engine?.relaunch(url)
            return
        }
        engine?.sendKey(action: 0, code: 3)
        engine?.sendKey(action: 1, code: 3)
    }

    @objc private func tapKeyboard() {
        if screenView.isFirstResponder {
            screenView.resignFirstResponder()
        } else {
            screenView.becomeFirstResponder()
        }
    }

    @objc private func tapOpenAPK() {
        guard embedded == nil else { return }
        guard presentedViewController == nil else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.item], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    @objc private func tapLogs() {
        let menu = UIAlertController(title: "Tinydroid 5 · Android 11", message: "Профиль включится при следующем запуске приложения. При сильном нагреве и в режиме энергосбережения предел — 30 FPS.", preferredStyle: .actionSheet)
        if let bridge = devices {
            menu.addAction(UIAlertAction(title:bridge.central == nil ? "Включить BLE" : "Отключить BLE",style:.default) { [weak bridge] _ in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { bridge?.toggle() }
            })
        }
        addDisplayActions(to: menu)
        for mode in DeviceProfile.allCases {
            let prefix = mode == DeviceProfile.current ? "✓ " : ""
            menu.addAction(UIAlertAction(title: prefix + mode.title, style: .default) { [weak self] _ in
                DeviceProfile.current = mode
                self?.statusLabel.text = "Следующий запуск · " + mode.title
            })
        }
        if let failure = lastFailure {
            menu.addAction(UIAlertAction(title: "Скопировать последнюю ошибку", style: .default) { [weak self] _ in
                UIPasteboard.general.string = failure
                self?.statusLabel.text = "Ошибка скопирована"
            })
        }
        menu.addAction(UIAlertAction(title: "Сеть и журнал", style: .default) { [weak self] _ in self?.openLogs() })
        menu.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
        menu.popoverPresentationController?.sourceView = navBar
        menu.popoverPresentationController?.sourceRect = navBar.bounds
        present(menu, animated: true)
    }

    private func openLogs() {
        let alert = UIAlertController(
            title: "Tinydroid (\(networkEnabled ? "Network ON" : "Network OFF"))",
            message: logLines.suffix(18).joined(separator: "\n"),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: networkEnabled ? "Отключить сеть" : "Включить сеть", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.networkEnabled.toggle()
            UserDefaults.standard.set(!self.networkEnabled, forKey: "td.offline")
            self.engine?.setNetworkEnabled(self.networkEnabled)
        })
        alert.addAction(UIAlertAction(title: "Скопировать журнал", style: .default) { [weak self] _ in
            UIPasteboard.general.string = self?.logLines.joined(separator: "\n")
        })
        alert.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
        if let pop = alert.popoverPresentationController {
            pop.sourceView = navBar
            pop.sourceRect = navBar.bounds
        }
        present(alert, animated: true)
    }

    func importAndOpenAPK(url: URL, temporary: Bool = false) {
        guard ["apk","apks","xapk","apkm","apk+","zip"].contains(url.pathExtension.lowercased()) else {
            statusLabel.text = "Выбери APK, APKS, APKM, XAPK или ZIP с APK"
            return
        }
        statusLabel.text = "Импорт · " + url.lastPathComponent
        let accessed = url.startAccessingSecurityScopedResource()
        guard let engine = engine else {
            if temporary { try? FileManager.default.removeItem(at: url) }
            if accessed { url.stopAccessingSecurityScopedResource() }
            statusLabel.text = "Сначала запусти Android"
            return
        }
        engine.importAPK(from: url) { [weak self] result in
            if accessed { url.stopAccessingSecurityScopedResource() }
            if temporary { try? FileManager.default.removeItem(at: url) }
            switch result {
            case .success(let guest):
                self?.statusLabel.text = "Opening \((guest as NSString).lastPathComponent)…"
            case .failure(let err):
                self?.statusLabel.text = err.localizedDescription
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if urls.count == 1 {
            importAndOpenAPK(url: url)
            return
        }
        statusLabel.text = "Подготовка частей APK · \(urls.count)"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let archive = try SplitArchive.build(urls)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else {
                        try? FileManager.default.removeItem(at: archive)
                        return
                    }
                    self.importAndOpenAPK(url: archive, temporary: true)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.statusLabel.text = error.localizedDescription }
            }
        }
    }

    // MARK: - TinydroidEngineDelegate

    func engine(_ engine: TinydroidEngine, didProduceFrame image: GuestFrame) {
        if embedded != nil && resume.isHidden {
            loading.stopAnimating()
            cover.isHidden = true
        }
        screenView.updateFrame(image)
    }

    func engine(_ engine: TinydroidEngine, didChangeSize width: Int, height: Int) {
        screenView.androidWidth = CGFloat(width)
        screenView.androidHeight = CGFloat(height)
    }

    func engine(_ engine: TinydroidEngine, editorType: UInt32) {
        screenView.useEditor(editorType)
    }

    func engine(_ engine: TinydroidEngine, didToggleKeyboard visible: Bool) {
        if visible {
            screenView.becomeFirstResponder()
        } else {
            screenView.resignFirstResponder()
        }
    }

    func engine(_ engine: TinydroidEngine, didRequestFilePicker: Void) {
        tapOpenAPK()
    }

    func engine(_ engine: TinydroidEngine, didRequestLink url: URL) {
        guard presentedViewController == nil, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return }
        let dialog = UIAlertController(title: "Открыть ссылку в iOS?", message: host, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        dialog.addAction(UIAlertAction(title: "Открыть", style: .default) { _ in
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        })
        present(dialog, animated: true)
    }

    func engine(_ engine: TinydroidEngine, didReceiveStatus text: String) {
        statusLabel.text = text
    }

    func engine(_ engine: TinydroidEngine, didAppendLog line: String) {
        if line.hasPrefix("event[crash]") || line.hasPrefix("boot error:") {
            lastFailure = String(line.prefix(1024))
        }
        logLines.append(String(line.prefix(4096)))
        if logLines.count > 400 {
            logLines.removeFirst(100)
        }
    }
}
