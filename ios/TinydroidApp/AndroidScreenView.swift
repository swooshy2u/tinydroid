import UIKit

final class AndroidScreenView: UIView, UIKeyInput {
    var androidWidth: CGFloat = 720 { didSet { setNeedsLayout() } }
    var androidHeight: CGFloat = 1280 { didSet { setNeedsLayout() } }

    var onTouch: ((Int32, Int32, Float, Float) -> Void)?
    var onText: ((String) -> Void)?
    var onKey: ((Int32, Int32) -> Void)?

    private var contacts: [ObjectIdentifier: Int32] = [:]
    private var metal: MetalDisplay?
    private(set) var frames = 0
    var renderer: String { metal == nil ? "CPU" : "Metal" }
    private let imageLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .linear
        layer.addSublayer(imageLayer)
        if !UserDefaults.standard.bool(forKey: "td.cpu"), let gpu = MetalDisplay() {
            metal = gpu
            gpu.fallback = { [weak self] frame in
                self?.metal?.layer.removeFromSuperlayer()
                self?.metal = nil
                self?.updateFrame(frame)
            }
            gpu.rendered = { [weak self] in self?.frames += 1 }
            layer.addSublayer(gpu.layer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        metal?.layer.frame = contentRect()
        CATransaction.commit()
    }

    func updateFrame(_ frame: GuestFrame) {
        if let gpu = metal {
            gpu.draw(frame)
            return
        }
        guard let image = frame.image() else { return }
        frames += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        CATransaction.commit()
    }

    private func contentRect() -> CGRect {
        guard bounds.width > 0, bounds.height > 0, androidWidth > 0, androidHeight > 0 else { return bounds }
        let scale = min(bounds.width / androidWidth, bounds.height / androidHeight)
        let w = androidWidth * scale
        let h = androidHeight * scale
        return CGRect(x: (bounds.width - w) * 0.5, y: (bounds.height - h) * 0.5, width: w, height: h)
    }

    private func mapPoint(_ pt: CGPoint) -> (Float, Float) {
        let r = contentRect()
        let nx = max(0, min(1, (pt.x - r.minX) / max(1, r.width)))
        let ny = max(0, min(1, (pt.y - r.minY) / max(1, r.height)))
        return (Float(min(androidWidth - 1, nx * androidWidth)), Float(min(androidHeight - 1, ny * androidHeight)))
    }

    private func contacts(_ touches: Set<UITouch>, action: Int32) {
        for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let id = ObjectIdentifier(t)
            let point = t.location(in: self)
            if action == 0 {
                guard contentRect().contains(point),
                      let slot = (Int32(0)..<10).first(where: { !contacts.values.contains($0) }) else { continue }
                contacts[id] = slot
            }
            guard let slot = contacts[id] else { continue }
            let (x,y) = mapPoint(point)
            onTouch?(slot, action, x, y)
            if action == 1 || action == 3 { contacts.removeValue(forKey: id) }
        }
    }

    func cancelContacts() {
        for slot in contacts.values.sorted(by: >) { onTouch?(slot, 3, 0, 0) }
        contacts.removeAll()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { contacts(touches, action: 0) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { contacts(touches, action: 2) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { contacts(touches, action: 1) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { contacts(touches, action: 3) }

    var keyboardType: UIKeyboardType = .default
    var isSecureTextEntry: Bool = false

    func useEditor(_ type: UInt32) {
        let variation = type & 0xff0
        let kind = type & 15
        let keyboard: UIKeyboardType
        switch kind {
        case 2:
            keyboard = type & 0x1000 != 0 ? .numbersAndPunctuation : (type & 0x2000 != 0 ? .decimalPad : .numberPad)
        case 3: keyboard = .phonePad
        case 4: keyboard = .numbersAndPunctuation
        case 1 where variation == 0x10: keyboard = .URL
        case 1 where variation == 0x20 || variation == 0xd0: keyboard = .emailAddress
        default: keyboard = .default
        }
        let secure = (kind == 2 && variation == 0x10) || (kind == 1 && [0x80, 0xe0].contains(variation))
        guard keyboard != keyboardType || secure != isSecureTextEntry else { return }
        keyboardType = keyboard
        isSecureTextEntry = secure
        if isFirstResponder { reloadInputViews() }
    }

    private lazy var keyboardBar: UIToolbar = {
        let bar = UIToolbar()
        bar.items = [
            UIBarButtonItem(title: "Ввод", style: .plain, target: self, action: #selector(enter)),
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Скрыть", style: .done, target: self, action: #selector(hideKeyboard))
        ]
        bar.sizeToFit()
        return bar
    }()
    override var inputAccessoryView: UIView? { keyboardBar }
    @objc private func enter() { insertText("\n") }
    @objc private func hideKeyboard() { resignFirstResponder() }

    // MARK: - UIKeyInput

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none

    func insertText(_ text: String) {
        if text == "\n" {
            onKey?(0, 66)
            onKey?(1, 66)
        } else {
            onText?(text)
        }
    }

    func deleteBackward() {
        onKey?(0, 67)
        onKey?(1, 67)
    }
}
