import SwiftUI
import UIKit
import Combine
import CoreBluetooth

private func num(_ s: String) -> Double { Double(s.trimmed) ?? 0 }
private func money(_ v: Double) -> String { Formatters.money(v) }
private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - 原生开单

struct OrderView: View {
    @State private var customers: [Customer] = SQLiteDB.shared.getCustomers()
    @State private var customerIndex = 0
    @State private var keyword = ""
    @State private var scanText = ""
    @State private var products: [Product] = SQLiteDB.shared.queryProducts()
    @State private var cart: [OrderItem] = []
    @State private var discount = "0"
    @State private var paid = "0"
    @State private var remark = ""
    @State private var paymentMethod = "赊账"
    @State private var lastOrder: SalesOrder?
    @State private var showScanner = false
    @State private var showPrintAsk = false
    @State private var notice = ""
    private let payments = ["赊账", "现结", "微信", "支付宝", "现金", "转账"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("开单（离线可用）").font(.title2).bold().foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))

                GroupBox(label: Text("1. 选择客户")) {
                    Picker("客户", selection: $customerIndex) {
                        Text("请选择客户").tag(0)
                        ForEach(Array(customers.enumerated()), id: \.element.id) { pair in
                            Text(pair.element.name + (pair.element.balance > 0 ? "（欠 ¥\(money(pair.element.balance))）" : "")).tag(pair.offset + 1)
                        }
                    }
                    .pickerStyle(.menu)
                }

                GroupBox(label: Text("2. 扫码 / 搜索款号、条码、颜色")) {
                    HStack {
                        TextField("扫码枪直接扫或手输款号", text: $scanText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { handleScan(scanText); scanText = "" }
                        Button("摄像头扫码") { showScanner = true }
                            .buttonStyle(.bordered)
                    }
                    HStack {
                        TextField("筛选款号 / 颜色 / 尺码", text: $keyword)
                            .textFieldStyle(.roundedBorder)
                        Button("搜索") { products = SQLiteDB.shared.queryProducts(keyword: keyword) }
                            .buttonStyle(.borderedProminent)
                    }
                    ForEach(products.prefix(40)) { p in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).font(.subheadline)
                                Text("库存 \(p.stock) · ¥\(money(p.wholesalePrice))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("+ 加入") { addProduct(p) }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        .padding(.vertical, 3)
                        Divider()
                    }
                }

                GroupBox(label: Text("3. 本单明细")) {
                    if cart.isEmpty {
                        Text("暂无明细，扫码或点上方「+ 加入」").font(.caption).foregroundColor(.secondary)
                    } else {
                        ForEach(Array(cart.enumerated()), id: \.element.id) { pair in
                            let item = pair.element
                            let idx = pair.offset
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(item.styleNo) \(item.color) \(item.size)  ¥\(money(item.price))")
                                        .font(.subheadline)
                                    Text("金额 ¥\(money(item.amount))").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("−") { changeQty(idx, -1) }.buttonStyle(.bordered).controlSize(.small)
                                Text("\(item.qty)").bold().frame(minWidth: 22)
                                Button("+") { changeQty(idx, 1) }.buttonStyle(.bordered).controlSize(.small)
                                Button("删") { removeItem(idx) }.buttonStyle(.bordered).controlSize(.small)
                            }
                            .padding(.vertical, 3)
                            Divider()
                        }
                    }
                    Text(summaryText).font(.headline).foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))
                }

                GroupBox(label: Text("4. 收款与备注")) {
                    HStack {
                        TextField("优惠", text: $discount).textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                        TextField("已收", text: $paid).textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                    }
                    Picker("付款方式", selection: $paymentMethod) {
                        ForEach(payments, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.menu)
                    TextField("备注", text: $remark).textFieldStyle(.roundedBorder)
                }

                Button("提交开单（离线先存本机）") { submitOrder() }
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                Button("蓝牙 / Wi-Fi 打印最近一单") { showPrintAsk = true }
                    .buttonStyle(.bordered).frame(maxWidth: .infinity)
                if !notice.isEmpty { Text(notice).font(.caption).foregroundColor(.secondary) }
            }
            .padding()
        }
        .sheet(isPresented: $showScanner) {
            BarcodeScannerView { code in
                showScanner = false
                handleScan(code)
            }
        }
        .alert("是否打印小票？", isPresented: $showPrintAsk) {
            Button("打印") { if let o = lastOrder { printOrder(o) } }
            Button("不打印", role: .cancel) {}
        } message: {
            Text("使用已连接的 BLE 蓝牙或 Wi-Fi 热敏打印机")
        }
        .onAppear { refresh() }
    }

    private var summaryText: String {
        var qty = 0
        var subtotal = 0.0
        for it in cart { qty += it.qty; subtotal += it.amount }
        let finalAmount = max(0, subtotal - num(discount))
        let unpaid = max(0, finalAmount - num(paid))
        return "合计 \(qty) 件 · 金额 ¥\(money(subtotal)) · 已收 ¥\(money(num(paid))) · 欠款 ¥\(money(unpaid))"
    }

    private func refresh() {
        customers = SQLiteDB.shared.getCustomers()
        products = SQLiteDB.shared.queryProducts(keyword: keyword)
    }

    private func handleScan(_ raw: String) {
        let code = raw.trimmed
        guard !code.isEmpty else { return }
        if let p = SQLiteDB.shared.findProduct(code: code) {
            addProduct(p)
            notice = "已扫入 \(p.displayName)"
        } else {
            keyword = code
            products = SQLiteDB.shared.queryProducts(keyword: code)
            notice = "本机未找到 \(code)，已按款号搜索"
        }
    }

    private func addProduct(_ p: Product) {
        if let idx = cart.firstIndex(where: { $0.productId == p.id }) {
            cart[idx].qty += 1
        } else {
            var it = OrderItem()
            it.id = "oi-" + UUID().uuidString
            it.productId = p.id
            it.code = p.code
            it.styleNo = p.styleNo
            it.color = p.color
            it.size = p.size
            it.pantsType = p.pantsType
            it.qty = 1
            it.price = p.wholesalePrice
            cart.append(it)
        }
    }

    private func changeQty(_ idx: Int, _ delta: Int) {
        guard idx < cart.count else { return }
        cart[idx].qty += delta
        if cart[idx].qty <= 0 { cart.remove(at: idx) }
    }

    private func removeItem(_ idx: Int) {
        guard idx < cart.count else { return }
        cart.remove(at: idx)
    }

    private func submitOrder() {
        guard !cart.isEmpty else { notice = "请先添加商品明细"; return }
        guard customerIndex > 0 && customerIndex <= customers.count else { notice = "请选择客户"; return }
        let customer = customers[customerIndex - 1]
        var totalQty = 0
        var subtotal = 0.0
        for it in cart { totalQty += it.qty; subtotal += it.amount }
        let discountAmt = num(discount)
        let paidAmt = num(paid)
        let finalAmount = max(0, subtotal - discountAmt)
        let unpaid = max(0, finalAmount - paidAmt)
        let date = Formatters.dateTime
        let day = Formatters.dayCompact
        let seq = APIClient.shared.orderSeq + 1
        APIClient.shared.orderSeq = seq

        var order = SalesOrder()
        order.id = "ord-" + UUID().uuidString
        order.orderNo = "XS\(day)" + String(format: "%04d", seq)
        order.operation = "create"
        order.operationId = "order-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        order.customerId = customer.id
        order.customerName = customer.name
        order.orderDate = date
        order.createdAt = date
        order.totalQty = totalQty
        order.subtotal = subtotal
        order.discountAmount = discountAmt
        order.finalAmount = finalAmount
        order.paidAmount = paidAmt
        order.unpaidAmount = unpaid
        order.paymentMethod = paymentMethod
        order.remark = remark.trimmed
        order.status = "confirmed"
        order.items = cart

        SQLiteDB.shared.saveLocalOrder(order)
        lastOrder = order
        cart = []
        discount = "0"
        paid = "0"
        remark = ""
        refresh()
        Task { @MainActor in
            let msg = await SyncEngine.shared.flush()
            notice = "已存本机 · \(msg)"
            showPrintAsk = true
        }
    }

    private func printOrder(_ order: SalesOrder) {
        ThermalPrinter.shared.print(order) { msg in
            notice = msg
        }
    }
}

// MARK: - 本地库存

struct StockView: View {
    @State private var keyword = ""
    @State private var lowOnly = false
    @State private var list: [Product] = SQLiteDB.shared.queryProducts()
    @State private var syncing = false
    @State private var notice = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("本地库存").font(.title2).bold().foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))
                let st = SQLiteDB.shared.stats
                Text("本地 SKU \(st.products) 个 · 低库存 \(st.lowStock) 个 · 待上传 \(st.pending) 笔 · 上次同步 \(APIClient.shared.lastSync)")
                    .font(.caption).foregroundColor(.secondary)

                GroupBox {
                    TextField("款号 / 颜色 / 尺码 / 条码", text: $keyword)
                        .textFieldStyle(.roundedBorder)
                    Toggle("只看低库存 / 缺货", isOn: $lowOnly)
                    Button("查询") { doSearch() }.buttonStyle(.borderedProminent)
                }
                GroupBox {
                    ForEach(list.prefix(120)) { p in
                        HStack {
                            Text(p.displayName).font(.subheadline)
                            Spacer()
                            Text("库存 \(p.stock) · ¥\(money(p.wholesalePrice))")
                                .font(.subheadline)
                                .foregroundColor(p.stock <= p.minStock ? .red : Color(red: 0.09, green: 0.37, blue: 0.65))
                        }
                        .padding(.vertical, 3)
                        Divider()
                    }
                }
                Button(syncing ? "同步中…" : "同步服务器最新库存") {
                    syncing = true
                    Task { @MainActor in
                        notice = await SyncEngine.shared.sync()
                        syncing = false
                        doSearch()
                    }
                }
                .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                if !notice.isEmpty { Text(notice).font(.caption).foregroundColor(.secondary) }
            }
            .padding()
        }
        .onAppear { doSearch() }
    }

    private func doSearch() {
        list = SQLiteDB.shared.queryProducts(keyword: keyword, lowStockOnly: lowOnly)
    }
}

// MARK: - 原生相机拍新款

struct NewStyleView: View {
    @State private var image: UIImage?
    @State private var showPicker = false
    @State private var styleNo = ""
    @State private var color = ""
    @State private var sizes = ""
    @State private var price = ""
    @State private var cost = "0"
    @State private var stock = "0"
    @State private var pantsType = ""
    @State private var submitting = false
    @State private var notice = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("原生相机拍新款").font(.title2).bold().foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))
                GroupBox {
                    Button("拍照 / 从相册选款图") { showPicker = true }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    if let img = image {
                        Image(uiImage: img)
                            .resizable().scaledToFit().frame(maxHeight: 240)
                            .cornerRadius(8)
                    } else {
                        Text("对准商品左上角落款拍照，上传后作为该款所有尺码主图")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                GroupBox(label: Text("款号与尺码矩阵（一次生成全尺码 SKU）")) {
                    TextField("款号，如 8816", text: $styleNo).textFieldStyle(.roundedBorder)
                    TextField("颜色，如 浅蓝", text: $color).textFieldStyle(.roundedBorder)
                    TextField("尺码，逗号分隔：27,28,29,30,31", text: $sizes).textFieldStyle(.roundedBorder)
                    TextField("批发价", text: $price).textFieldStyle(.roundedBorder).keyboardType(.decimalPad)
                    TextField("成本价", text: $cost).textFieldStyle(.roundedBorder).keyboardType(.decimalPad)
                    TextField("每个尺码初始库存", text: $stock).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                    TextField("裤型（可选）", text: $pantsType).textFieldStyle(.roundedBorder)
                    Button(submitting ? "上传中…" : "批量上新（离线也可保存）") { submit() }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                }
                if !notice.isEmpty { Text(notice).font(.caption).foregroundColor(.secondary) }
            }
            .padding()
        }
        .sheet(isPresented: $showPicker) { ImagePicker(image: $image) }
    }

    private func submit() {
        guard !styleNo.trimmed.isEmpty, !color.trimmed.isEmpty, !sizes.trimmed.isEmpty, !price.trimmed.isEmpty else {
            notice = "款号、颜色、尺码、批发价不能为空"; return
        }
        let sizeList = sizes.split(whereSeparator: { $0 == "，" || $0 == "," || $0 == "/" || $0.isWhitespace }).map(String.init)
        guard !sizeList.isEmpty else { notice = "请至少填写一个尺码"; return }
        let wholesale = num(price), costVal = num(cost), stockVal = Int(num(stock))
        var products: [[String: Any]] = []
        for size in sizeList {
            products.append([
                "id": "prd-" + UUID().uuidString,
                "code": "\(styleNo.trimmed)-\(color.trimmed)-\(size)",
                "styleNo": styleNo.trimmed,
                "color": color.trimmed,
                "size": size,
                "pantsType": pantsType.trimmed,
                "barcode": "",
                "wholesalePrice": wholesale,
                "costPrice": costVal,
                "retailPrice": wholesale,
                "stock": stockVal,
                "minStock": 0,
                "hidden": false
            ])
        }
        let operationId = "matrix-" + UUID().uuidString
        var payload: [String: Any] = ["products": products, "operationId": operationId]
        if let img = image {
            payload["styleImages"] = [compressedDataURL(img)]
        }
        let payloadString = (try? JSONSerialization.data(withJSONObject: payload)).flatMap {
            String(data: $0, encoding: .utf8)
        } ?? ""

        if !APIClient.shared.isOnline || !APIClient.shared.isLoggedIn {
            SQLiteDB.shared.enqueue(kind: "product_batch", payload: payloadString, refId: operationId)
            notice = "已离线保存 \(products.count) 个 SKU，联网后自动上新"
            reset()
            return
        }
        submitting = true
        Task { @MainActor in
            do {
                let saved = try await APIClient.shared.createProductsBatch(payload: payload)
                SQLiteDB.shared.upsertProducts(saved)
                notice = "上新成功：\(products.count) 个 SKU"
                reset()
            } catch {
                SQLiteDB.shared.enqueue(kind: "product_batch", payload: payloadString, refId: operationId)
                notice = "上传失败，已转入离线队列：\(error.localizedDescription)"
            }
            submitting = false
        }
    }

    private func reset() {
        image = nil; styleNo = ""; color = ""; sizes = ""; price = ""; cost = "0"; stock = "0"; pantsType = ""
    }
}

// MARK: - 设置 / 登录 / 打印

struct SettingsView: View {
    @Binding var loggedIn: Bool
    @State private var username = ""
    @State private var password = ""
    @State private var serverURL = APIClient.shared.baseURL
    @State private var bleDevices: [CBPeripheral] = []
    @State private var wifiHost = SQLiteDB.shared.setting("printer_host")
    @State private var wifiPort = String(SQLiteDB.shared.setting("printer_port", default: "9100"))
    @State private var notice = ""
    @State private var syncing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("设置与同步").font(.title2).bold().foregroundColor(Color(red: 0.09, green: 0.37, blue: 0.65))
                let st = SQLiteDB.shared.stats
                Text("账号：\(APIClient.shared.userName.isEmpty ? "未登录" : APIClient.shared.userName) · 上次同步 \(APIClient.shared.lastSync) · 待上传 \(st.pending) 笔")
                    .font(.caption).foregroundColor(.secondary)

                GroupBox(label: Text("登录 berrychic.site")) {
                    TextField("账号", text: $username).textFieldStyle(.roundedBorder)
                    SecureField("密码", text: $password).textFieldStyle(.roundedBorder)
                    Button("登录并同步") { doLogin() }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    Button(syncing ? "同步中…" : "立即同步库存 / 上传离线单") {
                        syncing = true
                        Task { @MainActor in
                            notice = await SyncEngine.shared.sync()
                            syncing = false
                        }
                    }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }

                GroupBox(label: Text("蓝牙 / Wi-Fi 热敏打印机")) {
                    Text("BLE：\(ThermalPrinter.shared.connectedName.isEmpty ? "未连接" : ThermalPrinter.shared.connectedName)")
                        .font(.caption)
                    Text(ThermalPrinter.shared.status).font(.caption).foregroundColor(.secondary)
                    Button("扫描 BLE 打印机") { ThermalPrinter.shared.startScan() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    ForEach(bleDevices, id: \.identifier) { dev in
                        Button(dev.name ?? "未命名设备") { ThermalPrinter.shared.connect(dev) }
                            .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    }
                    Divider()
                    TextField("Wi-Fi 打印机 IP（如 192.168.1.50）", text: $wifiHost)
                        .textFieldStyle(.roundedBorder)
                    TextField("端口，默认 9100", text: $wifiPort).textFieldStyle(.roundedBorder)
                    Button("测试打印小票") { testPrint() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Text("iOS 不支持经典蓝牙 SPP，请使用 BLE 或 Wi-Fi 款热敏打印机。")
                        .font(.caption).foregroundColor(.secondary)
                }

                GroupBox(label: Text("小票抬头与服务器")) {
                    TextField("档口名称", text: $storeName).textFieldStyle(.roundedBorder)
                    TextField("地址", text: $storeAddress).textFieldStyle(.roundedBorder)
                    TextField("手机/微信", text: $storePhone).textFieldStyle(.roundedBorder)
                    TextField("收款账号", text: $storeBank).textFieldStyle(.roundedBorder)
                    TextField("户名", text: $storeHolder).textFieldStyle(.roundedBorder)
                    TextField("售后条款", text: $receiptFooter).textFieldStyle(.roundedBorder)
                    TextField("服务器地址", text: $serverURL).textFieldStyle(.roundedBorder)
                    Button("保存设置") { saveSettings() }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                }

                Button("退出登录", role: .destructive) {
                    Task { @MainActor in
                        await APIClient.shared.logout()
                        loggedIn = false
                    }
                }.frame(maxWidth: .infinity)
                if !notice.isEmpty { Text(notice).font(.caption).foregroundColor(.secondary) }
            }
            .padding()
        }
        .onReceive(ThermalPrinter.shared.$discovered) { bleDevices = $0 }
    }

    @State private var storeName = SQLiteDB.shared.receiptSettings.storeName
    @State private var storeAddress = SQLiteDB.shared.receiptSettings.storeAddress
    @State private var storePhone = SQLiteDB.shared.receiptSettings.storePhone
    @State private var storeBank = SQLiteDB.shared.receiptSettings.storeBank
    @State private var storeHolder = SQLiteDB.shared.receiptSettings.storeHolder
    @State private var receiptFooter = SQLiteDB.shared.receiptSettings.receiptFooter

    private func doLogin() {
        guard !username.trimmed.isEmpty, !password.isEmpty else { notice = "请输入账号和密码"; return }
        Task { @MainActor in
            do {
                try await APIClient.shared.login(username: username.trimmed, password: password)
                password = ""
                loggedIn = true
                notice = await SyncEngine.shared.sync()
            } catch {
                notice = "登录失败：\(error.localizedDescription)"
            }
        }
    }

    private func saveSettings() {
        let db = SQLiteDB.shared
        db.setSetting("storeName", storeName)
        db.setSetting("storeAddress", storeAddress)
        db.setSetting("storePhone", storePhone)
        db.setSetting("storeBank", storeBank)
        db.setSetting("storeHolder", storeHolder)
        db.setSetting("receiptFooter", receiptFooter)
        db.setSetting("printer_host", wifiHost.trimmed)
        db.setSetting("printer_port", wifiPort.trimmed.isEmpty ? "9100" : wifiPort.trimmed)
        APIClient.shared.baseURL = serverURL.trimmed
        notice = "设置已保存"
    }

    private func testPrint() {
        var o = SalesOrder()
        o.orderNo = "TEST-001"
        o.orderDate = "测试小票"
        o.customerName = "档口测试"
        ThermalPrinter.shared.print(o) { msg in notice = msg }
    }
}
