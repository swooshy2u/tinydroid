import UIKit

/// Navigation gestures belong to the edges. Android keeps multi-touch in the middle.
extension MainViewController {
    func setupPresentation() {
        let left = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePan(_:)))
        left.edges = .left
        let right = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePan(_:)))
        right.edges = .right
        for gesture in [left, right] {
            gesture.delaysTouchesBegan = true
            view.addGestureRecognizer(gesture)
        }
        let home = UISwipeGestureRecognizer(target: self, action: #selector(homeSwipe))
        home.direction = .up
        home.numberOfTouchesRequired = 3
        view.addGestureRecognizer(home)
        let safe = view.safeAreaLayoutGuide
        meter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        meter.textColor = UIColor(red: 0.53, green: 1, blue: 0.85, alpha: 1)
        meter.backgroundColor = UIColor(white: 0.04, alpha: 0.85)
        meter.textAlignment = .center
        meter.layer.cornerRadius = 9
        meter.clipsToBounds = true
        meter.translatesAutoresizingMaskIntoConstraints = false
        meter.isUserInteractionEnabled = false
        hint.font = .systemFont(ofSize: 13, weight: .semibold)
        hint.textColor = .white
        hint.backgroundColor = UIColor(white: 0.04, alpha: 0.90)
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.layer.cornerRadius = 12
        hint.clipsToBounds = true
        hint.isHidden = true
        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(meter)
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            meter.topAnchor.constraint(equalTo: screenView.topAnchor, constant: 4),
            meter.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -10),
            meter.heightAnchor.constraint(equalToConstant: 23),
            meter.widthAnchor.constraint(equalToConstant: 176),
            hint.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -20),
            hint.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -24),
            hint.heightAnchor.constraint(greaterThanOrEqualToConstant: 52)
        ])
        setMeter(UserDefaults.standard.bool(forKey: "td.meter"))
    }

    @objc private func edgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard pan.state == .ended, presentedViewController == nil else { return }
        let distance = pan.translation(in: view).x
        if pan.edges == .right && distance < -40 {
            setFullscreen(!fullscreen)
        } else if pan.edges == .left && distance > 40 {
            tapBack()
        }
    }

    @objc private func homeSwipe() {
        guard presentedViewController == nil else { return }
        if embedded != nil { setFullscreen(false) } else { tapHome() }
    }

    func setFullscreen(_ on: Bool) {
        guard on != fullscreen else { return }
        screenView.cancelContacts()
        fullscreen = on
        NSLayoutConstraint.deactivate(on ? windowConstraints : fullConstraints)
        NSLayoutConstraint.activate(on ? fullConstraints : windowConstraints)
        navBar.isHidden = on
        statusLabel.isHidden = on
        screenView.layer.cornerRadius = on ? 0 : 14
        view.backgroundColor = on ? .black : UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        view.layoutIfNeeded()
        hint.isHidden = !on
        if on {
            hint.text = "   От правого края влево — вернуть панель   \nОт левого края вправо — назад"
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.hint.isHidden = true }
        }
    }

    func setMeter(_ enabled: Bool) {
        meterTimer?.invalidate()
        meterTimer = nil
        meter.isHidden = !enabled
        UserDefaults.standard.set(enabled, forKey: "td.meter")
        guard enabled else { return }
        meter.text = "Подсчёт кадров…"
        var last = screenView.frames
        var then = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let now = CACurrentMediaTime()
            let total = self.screenView.frames
            let fps = Int((Double(total - last) / max(0.1, now - then)).rounded())
            let mb = td_memory_mb()
            let memory = mb == 0 ? "–" : String(mb)
            self.meter.text = "\(self.screenView.renderer)  ·  \(fps) FPS  ·  \(memory) МБ"
            last = total
            then = now
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    func addDisplayActions(to menu: UIAlertController) {
        menu.addAction(UIAlertAction(title: "На весь экран", style: .default) { [weak self] _ in
            self?.setFullscreen(true)
        })
        menu.addAction(UIAlertAction(title: meter.isHidden ? "Показать FPS и память" : "Скрыть FPS и память", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.setMeter(self.meter.isHidden)
        })
        menu.addAction(UIAlertAction(title: "Повернуть Android", style: .default) { [weak self] _ in
            self?.screenView.cancelContacts()
            self?.engine?.turn()
        })
        let cpu = UserDefaults.standard.bool(forKey: "td.cpu")
        menu.addAction(UIAlertAction(title: cpu ? "Включить Metal при перезапуске" : "Отключить Metal при перезапуске", style: .default) { [weak self] _ in
            UserDefaults.standard.set(!cpu, forKey: "td.cpu")
            self?.statusLabel.text = "Перезапусти Tinydroid для смены вывода"
        })
    }
}
