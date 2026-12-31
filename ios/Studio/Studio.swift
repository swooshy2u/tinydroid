import UIKit
import ImageIO
import UniformTypeIdentifiers

@main
final class StudioApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]?) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = StudioController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

final class StudioController: UIViewController, UIDocumentPickerDelegate, UITextFieldDelegate {
    let mint = UIColor(red:0.47, green:0.96, blue:0.77, alpha:1)
    let deep = UIColor(red:0.045, green:0.08, blue:0.14, alpha:1)
    let panel = UIColor(red:0.10, green:0.16, blue:0.25, alpha:1)
    let name = UITextField()
    let preview = UIImageView()
    let picked = UILabel()
    let size = UILabel()
    let note = UILabel()
    let progress = UIProgressView(progressViewStyle:.default)
    let stack = UIStackView()
    let save = UIButton(type:.system)
    let build = UIButton(type:.system)
    var apk: URL?
    var result: URL?
    var artwork: UIImage?
    var choosingImage = false
    var exporting = false
    var busy = false

    func text(_ title: String, _ points: CGFloat, _ bold: Bool = false) -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: points, weight: bold ? .bold : .regular)
        label.textColor = bold ? .white : .init(white:0.78,alpha:1)
        label.numberOfLines = 0
        label.text = title
        return label
    }

    @discardableResult
    func button(_ title: String, _ symbol: String, _ action: Selector, _ b: UIButton = UIButton(type:.system), primary:Bool = false) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = title
        c.image = UIImage(systemName:symbol)
        c.imagePadding = 8
        c.baseForegroundColor = primary ? deep : mint
        c.baseBackgroundColor = primary ? mint : panel
        c.background.cornerRadius = 15
        c.contentInsets = .init(top:14, leading:12, bottom:14, trailing:12)
        b.configuration = c
        b.addTarget(self, action:action, for:.touchUpInside)
        return b
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = deep
        view.tintColor = mint
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        scroll.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo:safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo:safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo:safe.trailingAnchor),
            stack.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor,constant:22),
            stack.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-22),
            stack.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor,constant:22),
            stack.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor,constant:-22),
            stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-44)
        ])
        let accent = text("TINYDROID   /   STUDIO", 13, true)
        accent.textColor = mint
        stack.addArrangedSubview(accent)
        stack.addArrangedSubview(text("Собрать IPA",33,true))
        stack.addArrangedSubview(text("Один APK, своя иконка и прямой запуск на iPhone. Сборка проходит на устройстве.",16))
        stack.setCustomSpacing(24,after:stack.arrangedSubviews.last!)
        stack.addArrangedSubview(text("01    Приложение Android",17,true))
        picked.font = .systemFont(ofSize:17,weight:.semibold)
        picked.lineBreakMode = .byTruncatingMiddle
        size.font = .systemFont(ofSize:13)
        size.textColor = .lightGray
        let details = UIStackView(arrangedSubviews:[picked,size])
        details.axis = .vertical
        details.spacing = 5
        stack.addArrangedSubview(details)
        let choices = UIStackView(arrangedSubviews:[
            button("Выбрать APK","folder",#selector(pickAPK)),
            button("Пример","hand.tap",#selector(example))])
        choices.distribution = .fillEqually
        choices.spacing = 10
        stack.addArrangedSubview(choices)
        stack.setCustomSpacing(25,after:choices)
        stack.addArrangedSubview(text("02    Вид на экране «Домой»",17,true))
        name.delegate = self
        name.placeholder = "Название приложения"
        name.borderStyle = .roundedRect
        name.returnKeyType = .done
        name.autocorrectionType = .no
        name.addTarget(self,action:#selector(changed),for:.editingChanged)
        name.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        preview.layer.cornerRadius = 20
        preview.layer.cornerCurve = .continuous
        preview.clipsToBounds = true
        preview.widthAnchor.constraint(equalToConstant:88).isActive = true
        preview.heightAnchor.constraint(equalToConstant:88).isActive = true
        let edits = UIStackView(arrangedSubviews:[name,button("Своя иконка","photo",#selector(pickIcon))])
        edits.axis = .vertical
        edits.spacing = 8
        let appearance = UIStackView(arrangedSubviews:[preview,edits])
        appearance.alignment = .center
        appearance.spacing = 14
        stack.addArrangedSubview(appearance)
        stack.addArrangedSubview(text("Каждая сборка получает новый идентификатор. Для установки потребуется подпись или LiveContainer.",14))
        stack.addArrangedSubview(button("Собрать IPA","shippingbox",#selector(make),build,primary:true))
        progress.progressTintColor = mint
        progress.isHidden = true
        stack.addArrangedSubview(progress)
        note.numberOfLines = 0
        note.font = .systemFont(ofSize:15,weight:.medium)
        note.textColor = mint
        stack.addArrangedSubview(note)
        stack.addArrangedSubview(button("Сохранить IPA","square.and.arrow.down",#selector(exportIPA),save))
        stack.addArrangedSubview(text("Только для доверенных APK. Внутри остаётся Tinydroid и среда Android 11. Не используй для банковских операций.",13))
        example()
    }

    func textFieldShouldReturn(_ textField:UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func icon(_ pixels:Int) -> UIImage {
        let s = CGFloat(pixels)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size:CGSize(width:s,height:s),format:format).image { ctx in
            panel.setFill()
            ctx.fill(CGRect(x:0,y:0,width:s,height:s))
            if let image = artwork {
                let scale = s / max(1,min(image.size.width,image.size.height))
                let w = image.size.width * scale, h = image.size.height * scale
                image.draw(in:CGRect(x:(s-w)/2,y:(s-h)/2,width:w,height:h))
            } else {
                let letter = String((name.text ?? "").trimmingCharacters(in:.whitespaces).prefix(1)).uppercased() as NSString
                let attr: [NSAttributedString.Key:Any] = [.foregroundColor:mint,.font:UIFont.systemFont(ofSize:s*0.56,weight:.heavy)]
                let dims = letter.size(withAttributes:attr)
                letter.draw(at:CGPoint(x:(s-dims.width)/2,y:(s-dims.height)/2-s*0.035),withAttributes:attr)
            }
            mint.setFill()
            UIBezierPath(roundedRect:CGRect(x:s*0.605,y:s*0.72,width:s*0.31,height:s*0.185),cornerRadius:s*0.065).fill()
            let badge = "TD" as NSString
            let style: [NSAttributedString.Key:Any] = [.foregroundColor:deep,.font:UIFont.boldSystemFont(ofSize:s*0.127)]
            let rect = badge.size(withAttributes:style)
            badge.draw(at:CGPoint(x:s*0.76-rect.width/2,y:s*0.812-rect.height/2),withAttributes:style)
        }
    }

    @objc func changed() {
        if let result = result { try? FileManager.default.removeItem(at:result) }
        result = nil
        save.isHidden = true
        note.text = nil
        preview.image = icon(180)
    }

    func select(_ url:URL) {
        apk = url
        picked.text = url.lastPathComponent
        let count = (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        size.text = "Итоговый IPA ≈ " + ByteCountFormatter.string(fromByteCount: Int64(count)+48900000,countStyle:.file)
        name.text = String(url.deletingPathExtension().lastPathComponent.prefix(32))
        artwork = nil
        changed()
    }

    @objc func example() {
        if let demo = Bundle.main.url(forResource:"InputProbe",withExtension:"apk") {
            select(demo)
            note.text = "Выбран пример для проверки клавиатуры и касаний."
        }
    }
    @objc func pickIcon() { pick(true) }
    @objc func pickAPK() { pick(false) }
    func pick(_ image:Bool) {
        view.endEditing(true)
        exporting = false
        choosingImage = image
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:image ? [.image] : [.item],asCopy:true)
        picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first else { return }
        if exporting { exporting = false; note.text = "Готово. IPA сохранён в «Файлы»."; return }
        if choosingImage {
            let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:512,kCGImageSourceCreateThumbnailWithTransform:true]
            guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else {
                note.text = "Не удалось открыть изображение."
                return
            }
            artwork = UIImage(cgImage:cg)
            changed()
        } else {
            guard url.pathExtension.lowercased() == "apk" else { note.text = "Выбери один файл .apk"; return }
            select(url)
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { exporting = false }

    @objc func make() {
        guard !busy else { return }
        guard let apk = apk else { note.text = "Сначала выбери APK."; return }
        guard let template = Bundle.main.url(forResource:"Runtime",withExtension:"td") else {
            note.text = Composer.Issue.runtime.localizedDescription
            return
        }
        view.endEditing(true)
        let title = name.text ?? ""
        var icons = [Int:Data]()
        for n in [120,180] { icons[n] = icon(n).pngData() }
        changed()
        busy = true
        stack.isUserInteractionEnabled = false
        progress.isHidden = false
        progress.progress = 0
        note.text = "Сборка на iPhone…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let outcome:Result<URL,Error> = Result {
                var previous = -1
                let file = try Composer.make(template:template,apk:apk,title:title,icons:icons) { value in
                    let percent = Int(value*100)
                    if percent == previous { return }
                    previous = percent
                    DispatchQueue.main.async { [weak self] in self?.progress.progress = Float(value) }
                }
                let clean = title.components(separatedBy:CharacterSet(charactersIn:"/\\:")).joined(separator:"-")
                let safe = clean.first == "." || clean.utf8.count > 180 ? "Tinydroid" : clean
                let output = file.deletingLastPathComponent().appendingPathComponent(String(safe.prefix(28))+"-"+file.lastPathComponent.prefix(5)+".ipa")
                do { try FileManager.default.moveItem(at:file,to:output) }
                catch { try? FileManager.default.removeItem(at:file); throw error }
                return output
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.busy = false
                self.stack.isUserInteractionEnabled = true
                self.progress.isHidden = true
                switch outcome {
                case .failure(let e): self.note.text = e.localizedDescription
                case .success(let file):
                    self.result = file
                    self.save.isHidden = false
                    self.note.text = "Готово. Сохрани IPA и импортируй его в LiveContainer."
                    self.exportIPA()
                }
            }
        }
    }
    @objc func exportIPA() {
        guard let url = result else { return }
        exporting = true
        let picker = UIDocumentPickerViewController(forExporting:[url],asCopy:true)
        picker.delegate = self
        present(picker,animated:true)
    }
}
