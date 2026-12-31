import Foundation
import Combine
import CoreBluetooth
import Network

private let printerServiceUUIDs: [CBUUID] = [
    CBUUID(string: "FFE0"),
    CBUUID(string: "18F0"),
    CBUUID(string: "49535343-FE7D-4AE5-8FA9-9FAFD205E455"),
    CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2")
]
private let printerCharUUIDs: [CBUUID] = [
    CBUUID(string: "FFE1"),
    CBUUID(string: "2AF1"),
    CBUUID(string: "FFF2"),
    CBUUID(string: "49535343-8841-43F4-A8D4-ECBE34729BB3"),
    CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F")
]

/// iOS 热敏打印：BLE (CoreBluetooth) 与 Wi-Fi/网口 (TCP 9100) 双通道。
/// 注意：iOS 不开放经典蓝牙 SPP，仅支持 MFi 或 BLE/Wi-Fi 打印机。
@MainActor
final class ThermalPrinter: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = ThermalPrinter()

    @Published var discovered: [CBPeripheral] = []
    @Published var connectedName: String = ""
    @Published var status: String = "未连接打印机"
    @Published var scanning: Bool = false

    private var manager: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var pendingPrint: Data?

    var tcpHost: String {
        get { UserDefaults.standard.string(forKey: "printer_host") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "printer_host") }
    }
    var tcpPort: UInt16 {
        get { UInt16(UserDefaults.standard.integer(forKey: "printer_port") == 0 ? 9100 : UserDefaults.standard.integer(forKey: "printer_port")) }
        set { UserDefaults.standard.set(Int(newValue), forKey: "printer_port") }
    }

    override init() {
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard manager.state == .poweredOn else {
            status = "蓝牙未开启或不可用，请打开手机蓝牙"
            return
        }
        discovered = []
        scanning = true
        status = "正在扫描 BLE 热敏打印机…"
        manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func connect(_ p: CBPeripheral) {
        manager.stopScan()
        scanning = false
        peripheral = p
        p.delegate = self
        status = "正在连接 \(p.name ?? "打印机")…"
        manager.connect(p, options: nil)
    }

    func disconnect() {
        if let p = peripheral { manager.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        connectedName = ""
        status = "已断开打印机"
    }

    func print(_ order: SalesOrder, completion: @escaping (String) -> Void) {
        send(ReceiptBuilder.receipt(for: order), completion: completion)
    }

    /// 发送任意打印数据流（ESC/POS 小票或 TSPL 标签）
    func send(_ data: Data, completion: @escaping (String) -> Void) {
        if let p = peripheral, let ch = writeChar {
            writeBLE(data, peripheral: p, characteristic: ch, completion: completion)
        } else if !tcpHost.isEmpty {
            writeTCP(host: tcpHost, port: tcpPort, data: data, completion: completion)
        } else {
            status = "未连接打印机"
            completion("未连接打印机：请先选 BLE 打印机或填写 Wi-Fi 打印机地址")
        }
    }

    private func writeBLE(_ data: Data, peripheral p: CBPeripheral, characteristic ch: CBCharacteristic,
                          completion: @escaping (String) -> Void) {
        let type: CBCharacteristicWriteType = ch.properties.contains(.write) ? .withResponse : .withoutResponse
        let chunk = 120
        Task { @MainActor in
            var offset = 0
            while offset < data.count {
                let end = min(offset + chunk, data.count)
                p.writeValue(data.subdata(in: offset..<end), for: ch, type: type)
                offset = end
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            self.status = "打印数据已发送"
            completion("已发送至 \(self.connectedName)")
        }
    }

    private func writeTCP(host: String, port: UInt16, data: Data, completion: @escaping (String) -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            completion("打印机端口无效")
            return
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                conn.send(content: data, completion: .contentProcessed { err in
                    if let err = err {
                        completion("Wi-Fi 打印发送失败：\(err.localizedDescription)")
                    } else {
                        completion("小票已发送至 Wi-Fi 打印机 \(host):\(port)")
                    }
                    conn.cancel()
                })
            case .failed(let err):
                completion("Wi-Fi 打印连接失败：\(err.localizedDescription)")
            default:
                break
            }
        }
        conn.start(queue: .global())
    }

    // MARK: - CBCentralManagerDelegate

    @objc(centralManagerDidUpdateState:)
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            if central.state != .poweredOn { self.status = "蓝牙未开启或不可用" }
        }
    }

    @objc(centralManager:didDiscoverPeripheral:advertisementData:RSSI:)
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let name = peripheral.name, !name.isEmpty else { return }
        Task { @MainActor in
            if !self.discovered.contains(where: { $0.identifier == peripheral.identifier }) {
                self.discovered.append(peripheral)
            }
        }
    }

    @objc(centralManager:didConnectPeripheral:)
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.connectedName = peripheral.name ?? "打印机"
            self.status = "已连接 \(self.connectedName)，发现服务中…"
            peripheral.discoverServices(nil)
        }
    }

    @objc(centralManager:didFailToConnectPeripheral:error:)
    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.status = "连接失败：\(error?.localizedDescription ?? "未知原因")"
        }
    }

    // MARK: - CBPeripheralDelegate

    @objc(peripheral:didDiscoverServices:)
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil else { return }
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    @objc(peripheral:didDiscoverCharacteristicsForService:error:)
    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil else { return }
        for ch in service.characteristics ?? [] {
            if printerCharUUIDs.contains(ch.uuid) && (ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse)) {
                Task { @MainActor in
                    self.writeChar = ch
                    self.status = "打印机就绪：\(self.connectedName)"
                }
                return
            }
        }
        // 兼容自定义 UUID：选任意一个可写特征
        if let ch = (service.characteristics ?? []).first(where: {
            $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)
        }) {
            Task { @MainActor in
                self.writeChar = ch
                self.status = "打印机就绪：\(self.connectedName)"
            }
        }
    }
}

/// ESC/POS 小票生成（GBK 中文，与 Android 版及原销售单格式一致）
enum ReceiptBuilder {
    private static let initCmd: [UInt8] = [0x1B, 0x40]
    private static let center: [UInt8] = [0x1B, 0x61, 0x01]
    private static let left: [UInt8] = [0x1B, 0x61, 0x00]
    private static let boldOn: [UInt8] = [0x1B, 0x45, 0x01]
    private static let boldOff: [UInt8] = [0x1B, 0x45, 0x00]
    private static let cut: [UInt8] = [0x1D, 0x56, 0x42, 0x00]

    private static var gbk: String.Encoding {
        let cf = CFStringEncoding(0x80000628) // kCFStringEncodingGBK_95
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    static func receipt(for order: SalesOrder) -> Data {
        let s = SQLiteDB.shared.receiptSettings
        var data = Data(initCmd)
        func append(_ bytes: [UInt8]) { data.append(contentsOf: bytes) }
        func line(_ text: String) {
            data.append(contentsOf: (text + "\n").data(using: gbk) ?? text.data(using: .utf8)!)
        }

        append(center)
        append(boldOn)
        line(s.storeName)
        append(boldOff)
        append(left)
        line(s.storeAddress)
        line(s.storePhone)
        line(s.storeBank)
        line(s.storeHolder)
        line("-------------------------------")
        line("日期：" + order.orderDate)
        line("单号：" + order.orderNo)
        line("客户：" + order.customerName)
        line("-------------------------------")
        line(padRight("款号", 7) + padRight("颜色", 7) + padRight("尺码", 8)
             + padRight("数量", 5) + padRight("单价", 6) + "金额")

        var totalQty = 0
        var totalAmount = 0.0
        for it in order.items {
            totalQty += it.qty
            totalAmount += it.amount
            line(padRight(cutWidth(it.styleNo, 7), 7) + padRight(cutWidth(it.color, 7), 7)
                 + padRight(cutWidth(it.size, 8), 8) + padRight(String(it.qty), 5)
                 + padRight(Formatters.money(it.price), 6) + Formatters.money(it.amount))
        }
        line("-------------------------------")
        append(boldOn)
        line("合计：\(totalQty) 件    \(Formatters.money(totalAmount)) 元")
        append(boldOff)
        line("优惠：\(Formatters.money(order.discountAmount))  应收：\(Formatters.money(order.finalAmount))")
        line("已收：\(Formatters.money(order.paidAmount))  欠款：\(Formatters.money(order.unpaidAmount))")
        if !order.paymentMethod.isEmpty { line("付款：" + order.paymentMethod) }
        if !order.remark.isEmpty { line("备注：" + order.remark) }
        line("-------------------------------")
        append(center)
        for foot in s.receiptFooter.split(separator: "\n") {
            if !foot.trimmingCharacters(in: .whitespaces).isEmpty { line(String(foot).trimmingCharacters(in: .whitespaces)) }
        }
        append(left)
        append([0x0A, 0x0A, 0x0A])
        append(cut)
        return data
    }

    private static func displayWidth(_ ch: Character) -> Int {
        guard let scalar = ch.unicodeScalars.first else { return 1 }
        return scalar.value > 0x7F ? 2 : 1
    }

    private static func padRight(_ s: String, _ width: Int) -> String {
        var w = 0
        var out = ""
        for ch in s {
            let cw = displayWidth(ch)
            if w + cw > width { break }
            out.append(ch)
            w += cw
        }
        while w < width { out.append(" "); w += 1 }
        return out
    }

    private static func cutWidth(_ s: String, _ width: Int) -> String {
        var w = 0
        var out = ""
        for ch in s {
            let cw = displayWidth(ch)
            if w + cw > width { break }
            out.append(ch)
            w += cw
        }
        return out
    }
}
