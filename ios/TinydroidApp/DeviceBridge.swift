import UIKit
import AVFoundation
import CoreBluetooth

// One instance per guest. A guest is never given the CoreBluetooth identifier.
final class DeviceBridge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate,
                          UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    weak var controller: MainViewController?
    let session: UUID
    var central: CBCentralManager?
    var peers: [String:CBPeripheral] = [:]
    var ids: [UUID:String] = [:]
    var recent: [UUID:TimeInterval] = [:]
    var allowed = Set<String>()
    var reads = Set<String>()
    var changes = [String:Bool]()
    var discovered: [String:Int] = [:]
    var serviceError = Set<String>()
    weak var camera: UIImagePickerController?
    var active = true
    init(_ owner:MainViewController, _ session:UUID) {
        controller = owner
        self.session = session
        super.init()
    }
    private func emit(_ message:String, _ data:Data? = nil) {
        if active { controller?.engine?.deviceReply(session, message, data) }
    }
    private func status(_ text:String) { controller?.statusLabel.text = text }
    func reset() {
        active = false
        disable()
        camera?.dismiss(animated:false)
    }
    func disable() {
        let manager = central
        central = nil
        manager?.delegate = nil
        if manager?.state == .poweredOn {
            manager?.stopScan()
            for id in allowed {
                if let p = peers[id] { p.delegate = nil; manager?.cancelPeripheralConnection(p) }
            }
        }
        peers.removeAll()
        ids.removeAll()
        recent.removeAll()
        reads.removeAll()
        changes.removeAll()
        discovered.removeAll()
        serviceError.removeAll()
        allowed.removeAll()
        emit("off")
    }
    private func confirm(_ title:String,_ detail:String,_ done:@escaping (Bool)->Void) {
        guard let vc = controller, active, UIApplication.shared.applicationState == .active,
              vc.presentedViewController == nil else { done(false); return }
        let alert = UIAlertController(title:title,message:detail,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"Отмена",style:.cancel) { _ in done(false) })
        alert.addAction(UIAlertAction(title:"Разрешить",style:.default) { _ in
            // Let UIKit finish dismissing the alert before requesting another presentation.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                done(UIApplication.shared.applicationState == .active)
            }
        })
        vc.present(alert,animated:true)
    }
    func toggle() {
        if central != nil { disable(); status("Bluetooth отключён для приложения"); return }
        guard Bundle.main.object(forInfoDictionaryKey:"NSBluetoothAlwaysUsageDescription") != nil else {
            status("Контейнер без разрешения Bluetooth"); return
        }
        confirm("Разрешить BLE?", "Открытый APK сможет искать устройства поблизости. Каждое подключение нужно подтвердить отдельно. Доступ отключится при сворачивании.") { [weak self] ok in
            guard let self = self, self.active, ok else { return }
            self.central = CBCentralManager(delegate:self, queue:.main)
        }
    }
    func centralManagerDidUpdateState(_ manager:CBCentralManager) {
        guard manager === central else { return }
        if manager.state == .poweredOn {
            status("BLE включён для этого запуска")
            emit("on")
        } else if manager.state != .unknown && manager.state != .resetting {
            status(manager.state == .unauthorized ? "Bluetooth запрещён в настройках iOS" : "Bluetooth недоступен")
            disable()
        }
    }
    private func takePhoto() {
        guard Bundle.main.object(forInfoDictionaryKey:"NSCameraUsageDescription") != nil,
              UIImagePickerController.isSourceTypeAvailable(.camera) else {
            status("Камера недоступна в контейнере")
            emit("photo")
            return
        }
        confirm("Сделать фото для APK?", "После подтверждения снимок получит открытое Android-приложение.") { [weak self] ok in
            guard let self = self, self.active else { return }
            guard ok else { self.emit("photo"); return }
            AVCaptureDevice.requestAccess(for:.video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self, self.active else { return }
                    guard granted, let vc = self.controller, vc.presentedViewController == nil,
                          UIApplication.shared.applicationState == .active else {
                        self.status("Камера недоступна. Проверь доступ в iOS.")
                        self.emit("photo")
                        return
                    }
                    let picker = UIImagePickerController()
                    picker.sourceType = .camera
                    picker.cameraCaptureMode = .photo
                    picker.delegate = self
                    picker.modalPresentationStyle = .fullScreen
                    self.camera = picker
                    vc.present(picker,animated:true)
                }
            }
        }
    }
    func imagePickerControllerDidCancel(_ picker:UIImagePickerController) {
        picker.dismiss(animated:true)
        camera = nil
        emit("photo")
    }
    func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]) {
        picker.dismiss(animated:true)
        camera = nil
        guard active, let image = info[.originalImage] as? UIImage else { emit("photo"); return }
        let scale = min(1,1920 / max(1,max(image.size.width,image.size.height)))
        let bounds = CGRect(x:0,y:0,width:image.size.width*scale,height:image.size.height*scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size:bounds.size,format:format).jpegData(withCompressionQuality:0.88) { _ in image.draw(in:bounds) }
        emit("photo",jpeg.count <= 12*1024*1024 ? jpeg : nil)
    }
    private func uuid(_ id:CBUUID) -> String {
        let s = id.uuidString.lowercased()
        return s.count > 8 ? s : (s.count == 4 ? "0000" : "") + s + "-0000-1000-8000-00805f9b34fb"
    }
    func centralManager(_ manager:CBCentralManager, didDiscover p:CBPeripheral,
                        advertisementData ad:[String:Any],rssi RSSI:NSNumber) {
        guard manager === central, manager.isScanning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - (recent[p.identifier] ?? -1) < 0.24 { return }
        guard ids[p.identifier] != nil || ids.count < 256 else { return }
        recent[p.identifier] = now
        let id = ids[p.identifier] ?? String(format:"02:00:00:00:%02X:%02X",(ids.count+1)/256,(ids.count+1)%256)
        ids[p.identifier] = id
        peers[id] = p
        var data = Data()
        func field(_ type:UInt8,_ bytes:Data) {
            guard !bytes.isEmpty, bytes.count <= 254, data.count+bytes.count < 1500 else { return }
            data.append(UInt8(bytes.count+1))
            data.append(type)
            data.append(bytes)
        }
        if let name = ad[CBAdvertisementDataLocalNameKey] as? String { field(9,Data(name.utf8)) }
        if let manufacturer = ad[CBAdvertisementDataManufacturerDataKey] as? Data { field(255,manufacturer) }
        if let services = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            for service in services {
                field(service.data.count == 2 ? 3 : service.data.count == 4 ? 5 : 7, Data(service.data.reversed()))
            }
        }
        if let entries = ad[CBAdvertisementDataServiceDataKey] as? [CBUUID:Data] {
            for (key,value) in entries {
                field(key.data.count == 2 ? 22 : key.data.count == 4 ? 32 : 33,Data(key.data.reversed()) + value)
            }
        }
        if let power = ad[CBAdvertisementDataTxPowerLevelKey] as? NSNumber { field(10,Data([power.uint8Value])) }
        if data.isEmpty { data.append(0) }
        emit("adv \(id) \(RSSI.intValue) \(data.base64EncodedString())")
    }
    func receive(_ request:String) {
        guard active else { return }
        if request == "camera" { takePhoto(); return }
        guard let manager = central, manager.state == .poweredOn else { emit("off"); return }
        let a = request.components(separatedBy:" ")
        let op = a[0]
        if op == "scan" {
            manager.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
            return
        }
        if op == "stop" { manager.stopScan(); return }
        guard a.count >= 2 else { return }
        let id = a[1]
        guard let p = peers[id] else { if op == "connect" { emit("state \(id) 0 133") }; return }
        if op == "connect" {
            confirm("Подключить BLE-устройство?", "Открытый APK получит доступ к чтению и записи данных на устройстве «\(String((p.name ?? "Без имени").prefix(48)))». Разрешай только знакомые устройства.") { [weak self] ok in
                guard let self = self, self.central === manager else { return }
                guard ok else { self.emit("state \(id) 0 133"); return }
                self.allowed.insert(id)
                p.delegate = self
                manager.connect(p,options:nil)
            }
            return
        }
        guard allowed.contains(id) else { return }
        if op == "disconnect" { manager.cancelPeripheralConnection(p); return }
        guard p.state == .connected else { emit("state \(id) 0 133"); return }
        if op == "discover" { p.discoverServices(nil); return }
        if op == "mtu" {
            emit("mtu \(id) \(p.maximumWriteValueLength(for:.withoutResponse)+3)")
            return
        }
        guard a.count >= 4, let s = p.services?.first(where:{uuid($0.uuid) == a[2]}),
              let c = s.characteristics?.first(where:{uuid($0.uuid) == a[3]}) else { return }
        let path = "\(id) \(a[2]) \(a[3])"
        if op == "read" { reads.insert(path); p.readValue(for:c); return }
        guard a.count == 5 else { return }
        if op == "notify" || op == "subscribe" {
            let enable = a[4] == "1"
            if let pending = changes[path] {
                if pending != enable { emit("sub \(path) 133") }
                return
            }
            if c.isNotifying == enable { emit("sub \(path) 0") }
            else { changes[path] = enable; p.setNotifyValue(enable,for:c) }
        } else if op == "write" || op == "send" {
            let mode: CBCharacteristicWriteType = op == "send" ? .withoutResponse : .withResponse
            guard let data = Data(base64Encoded:a[4]), data.count <= p.maximumWriteValueLength(for:mode),
                  mode == .withResponse || p.canSendWriteWithoutResponse else {
                emit("written \(path) 13"); return
            }
            p.writeValue(data,for:c,type:mode)
            if mode == .withoutResponse { emit("written \(path) 0") }
        }
    }
    private func address(_ p:CBPeripheral) -> String? {
        guard let id = ids[p.identifier], allowed.contains(id), peers[id] === p else { return nil }
        return id
    }
    func centralManager(_ manager:CBCentralManager,didConnect p:CBPeripheral) {
        if let id = address(p) { emit("state \(id) 2 0") }
    }
    func centralManager(_ manager:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?) {
        if let id = address(p) { allowed.remove(id); emit("state \(id) 0 133") }
    }
    func centralManager(_ manager:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {
        if let id = address(p) {
            allowed.remove(id)
            reads = reads.filter { !$0.hasPrefix(id + " ") }
            changes = changes.filter { !$0.key.hasPrefix(id + " ") }
            discovered.removeValue(forKey:id)
            serviceError.remove(id)
            p.delegate = nil
            emit("state \(id) 0 \(error == nil ? 0 : 133)")
        }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        guard let id = address(p) else { return }
        let services = p.services ?? []
        guard error == nil && !services.isEmpty else { emit("done \(id) \(error == nil ? 0 : 133)"); return }
        discovered[id] = services.count
        serviceError.remove(id)
        for s in services { emit("service \(id) \(uuid(s.uuid))"); p.discoverCharacteristics(nil,for:s) }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard let id = address(p), let remaining = discovered[id] else { return }
        if error != nil { serviceError.insert(id) }
        for c in s.characteristics ?? [] { emit("char \(id) \(uuid(s.uuid)) \(uuid(c.uuid)) \(c.properties.rawValue)") }
        discovered[id] = remaining - 1
        if remaining == 1 { emit("done \(id) \(serviceError.contains(id) ? 133 : 0)") }
    }
    private func path(_ p:CBPeripheral,_ c:CBCharacteristic) -> String? {
        guard let id = address(p), let service = c.service else { return nil }
        return "\(id) \(uuid(service.uuid)) \(uuid(c.uuid))"
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        guard let key = path(p,c) else { return }
        let kind = reads.remove(key) == nil ? "value" : "read"
        let bytes = c.value ?? Data()
        guard bytes.count <= 512 else { return }
        emit("\(kind) \(key) \(error == nil ? 0 : 133) \(bytes.base64EncodedString())")
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        if let key = path(p,c) { emit("written \(key) \(error == nil ? 0 : 133)") }
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        if let key = path(p,c) { changes.removeValue(forKey:key); emit("sub \(key) \(error == nil ? 0 : 133)") }
    }
}
