import SwiftUI
import Combine
import CoreBluetooth

// MARK: - 汉印 D25BT 编码标签打印（TSPL / ESC/POS）

struct LabelView: View {
    @State private var keyword = ""
    @State private var products: [Product] = SQLiteDB.shared.queryProducts(limit: 60)
    @State private var queue: [LabelItem] = []
    @State private var cfg = LabelSettings.load()
    @State private var protocolIndex = LabelSettings.load().protocolName == "escpos" ? 1 : 0
    @State private var labelWidth = String(LabelSettings.load().labelWidth)
    @State private var labelHeight = String(LabelSettings.load().labelHeight)
    @State private var labelGap = String(LabelSettings.load().gap)
    @State private var bleDevices: [CBPeripheral] = []
    @State private var notice = ""

    private let protocols = ["TSPL 标签纸（汉印 D25BT 默认）", "ESC/POS 连续纸"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("汉印标签打印").font(.title2).bold().foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))

                GroupBox(label: Text("打印机连接")) {
                    Text("BLE：\(ThermalPrinter.shared.connectedName.isEmpty ? "未连接" : ThermalPrinter.shared.connectedName)")
                        .font(.caption)
                    Text(ThermalPrinter.shared.status).font(.caption).foregroundColor(.secondary)
                    Button("扫描 BLE 打印机（D25BT）") { ThermalPrinter.shared.startScan() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    ForEach(bleDevices, id: \.identifier) { dev in
                        Button(dev.name ?? "未命名设备") { ThermalPrinter.shared.connect(dev) }
                            .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    }
                    Text("iOS 不支持经典蓝牙 SPP；也可用 Wi-Fi/网口打印机（在设置页填 IP）。")
                        .font(.caption).foregroundColor(.secondary)
                }

                GroupBox(label: Text("1. 选择商品加入标签队列")) {
                    HStack {
                        TextField("筛选款号 / 颜色 / 尺码 / 条码", text: $keyword)
                            .textFieldStyle(.roundedBorder)
                        Button("查询") { doSearch() }.buttonStyle(.borderedProminent)
                    }
                    ForEach(products.prefix(60)) { p in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).font(.subheadline)
                                Text(p.pantsType.isEmpty ? "库存 \(p.stock)" : "\(p.pantsType) · 库存 \(p.stock)")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("+ 标签") { addProduct(p) }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        .padding(.vertical, 3)
                        Divider()
                    }
                }

                GroupBox(label: Text("2. 标签队列（可直接编辑 / 临时自定义）")) {
                    Button("+ 临时自定义标签") {
                        queue.append(LabelItem())
                    }.buttonStyle(.bordered).frame(maxWidth: .infinity)

                    if queue.isEmpty {
                        Text("尚未加入标签").font(.caption).foregroundColor(.secondary)
                    } else {
                        ForEach(queue.indices, id: \.self) { idx in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("标签 \(idx + 1)").font(.caption.bold())
                                    Spacer()
                                    Button("删除", role: .destructive) { queue.remove(at: idx) }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                                HStack {
                                    TextField("款号", text: $queue[idx].styleNo).textFieldStyle(.roundedBorder)
                                    TextField("颜色", text: $queue[idx].color).textFieldStyle(.roundedBorder)
                                }
                                HStack {
                                    TextField("裤型", text: $queue[idx].pantsType).textFieldStyle(.roundedBorder)
                                    TextField("尺码", text: $queue[idx].size).textFieldStyle(.roundedBorder)
                                }
                                HStack {
                                    Text("份数").font(.caption)
                                    TextField("份数", text: Binding(
                                        get: { String(queue[idx].qty) },
                                        set: { queue[idx].qty = Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1 }
                                    ))
                                    .textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                                    .frame(width: 70)
                                    Toggle("大字", isOn: $queue[idx].doubleSize)
                                    Spacer()
                                }
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                    Text("共 \(totalLabels) 张标签").font(.headline)
                }

                GroupBox(label: Text("3. 标签纸与协议")) {
                    Picker("协议", selection: $protocolIndex) {
                        ForEach(protocols.indices, id: \.self) { Text(protocols[$0]).tag($0) }
                    }.pickerStyle(.menu)
                    HStack {
                        TextField("宽 mm", text: $labelWidth).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                        TextField("高 mm", text: $labelHeight).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                        TextField("间隙 mm", text: $labelGap).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                    }
                    Button("保存标签设置") { saveSettings() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Button("打印标签自检页") { printSelfTest() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Text("D25BT 标签纸用 TSPL，默认 40×30mm、间隙 3mm、最大宽度 48mm；换连续纸时才切 ESC/POS。")
                        .font(.caption).foregroundColor(.secondary)
                }

                Button("打印全部标签（\(totalLabels) 张）") { printAll() }
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                if !notice.isEmpty { Text(notice).font(.caption).foregroundColor(.secondary) }
            }
            .padding()
        }
        .onReceive(ThermalPrinter.shared.$discovered) { bleDevices = $0 }
        .onAppear { doSearch() }
    }

    private var totalLabels: Int {
        queue.reduce(0) { $0 + $1.totalLabels }
    }

    private func doSearch() {
        products = SQLiteDB.shared.queryProducts(keyword: keyword, limit: 60)
    }

    private func addProduct(_ p: Product) {
        queue.append(LabelItem(
            styleNo: p.styleNo.isEmpty ? p.code : p.styleNo,
            color: p.color,
            pantsType: p.pantsType,
            size: p.size,
            qty: 1
        ))
    }

    private func saveSettings() {
        cfg.protocolName = protocolIndex == 1 ? "escpos" : "tspl"
        cfg.labelWidth = Int(labelWidth.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 40
        cfg.labelHeight = Int(labelHeight.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 30
        cfg.gap = Int(labelGap.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 3
        cfg.save()
        let saved = LabelSettings.load()
        cfg = saved
        labelWidth = String(saved.labelWidth)
        labelHeight = String(saved.labelHeight)
        labelGap = String(saved.gap)
        notice = "标签设置已保存（\(saved.protocolName == "tspl" ? "TSPL 标签纸" : "ESC/POS 连续纸")）"
    }

    private func printSelfTest() {
        saveSettings()
        ThermalPrinter.shared.send(LabelBuilder.selfTest(cfg)) { msg in notice = msg }
    }

    private func printAll() {
        guard !queue.isEmpty else { notice = "请先加入标签"; return }
        saveSettings()
        let data = LabelBuilder.codeLabels(queue, cfg: cfg)
        ThermalPrinter.shared.send(data) { msg in
            notice = "\(msg) · 共 \(totalLabels) 张标签"
        }
    }
}
