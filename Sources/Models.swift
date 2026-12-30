import Foundation

struct Product: Codable, Identifiable {
    var id: String = ""
    var code: String = ""
    var styleNo: String = ""
    var color: String = ""
    var size: String = ""
    var pantsType: String = ""
    var barcode: String = ""
    var wholesalePrice: Double = 0
    var costPrice: Double = 0
    var retailPrice: Double = 0
    var stock: Int = 0
    var minStock: Int = 0
    var image: String = ""
    var hidden: Bool = false
    var updatedAt: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        styleNo = try c.decodeIfPresent(String.self, forKey: .styleNo) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        size = try c.decodeIfPresent(String.self, forKey: .size) ?? ""
        pantsType = try c.decodeIfPresent(String.self, forKey: .pantsType) ?? ""
        barcode = try c.decodeIfPresent(String.self, forKey: .barcode) ?? ""
        wholesalePrice = try c.decodeIfPresent(Double.self, forKey: .wholesalePrice) ?? 0
        costPrice = try c.decodeIfPresent(Double.self, forKey: .costPrice) ?? 0
        retailPrice = try c.decodeIfPresent(Double.self, forKey: .retailPrice) ?? 0
        stock = try c.decodeIfPresent(Int.self, forKey: .stock) ?? 0
        minStock = try c.decodeIfPresent(Int.self, forKey: .minStock) ?? 0
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    var displayName: String {
        [styleNo, color, size].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

struct Customer: Codable, Identifiable {
    var id: String = ""
    var name: String = ""
    var phone: String = ""
    var tier: String = ""
    var creditLimit: Double = 0
    var balance: Double = 0
    var totalAmount: Double = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        tier = try c.decodeIfPresent(String.self, forKey: .tier) ?? ""
        creditLimit = try c.decodeIfPresent(Double.self, forKey: .creditLimit) ?? 0
        balance = try c.decodeIfPresent(Double.self, forKey: .balance) ?? 0
        totalAmount = try c.decodeIfPresent(Double.self, forKey: .totalAmount) ?? 0
    }
}

struct OrderItem: Codable, Identifiable {
    var id: String = ""
    var productId: String = ""
    var code: String = ""
    var styleNo: String = ""
    var color: String = ""
    var size: String = ""
    var pantsType: String = ""
    var qty: Int = 0
    var price: Double = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        productId = try c.decodeIfPresent(String.self, forKey: .productId) ?? ""
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        styleNo = try c.decodeIfPresent(String.self, forKey: .styleNo) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        size = try c.decodeIfPresent(String.self, forKey: .size) ?? ""
        pantsType = try c.decodeIfPresent(String.self, forKey: .pantsType) ?? ""
        qty = try c.decodeIfPresent(Int.self, forKey: .qty) ?? 0
        price = try c.decodeIfPresent(Double.self, forKey: .price) ?? 0
    }

    var amount: Double { Double(qty) * price }
}

struct SalesOrder: Codable, Identifiable {
    var id: String = ""
    var orderNo: String = ""
    var operation: String? = "create"
    var operationId: String = ""
    var customerId: String = ""
    var customerName: String = ""
    var orderDate: String = ""
    var createdAt: String = ""
    var totalQty: Int = 0
    var subtotal: Double = 0
    var discountAmount: Double = 0
    var finalAmount: Double = 0
    var paidAmount: Double = 0
    var unpaidAmount: Double = 0
    var paymentMethod: String = ""
    var remark: String = ""
    var status: String = "confirmed"
    var stockDeducted: Bool = false
    var items: [OrderItem] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        orderNo = try c.decodeIfPresent(String.self, forKey: .orderNo) ?? ""
        operation = try c.decodeIfPresent(String.self, forKey: .operation)
        operationId = try c.decodeIfPresent(String.self, forKey: .operationId) ?? ""
        customerId = try c.decodeIfPresent(String.self, forKey: .customerId) ?? ""
        customerName = try c.decodeIfPresent(String.self, forKey: .customerName) ?? ""
        orderDate = try c.decodeIfPresent(String.self, forKey: .orderDate) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        totalQty = try c.decodeIfPresent(Int.self, forKey: .totalQty) ?? 0
        subtotal = try c.decodeIfPresent(Double.self, forKey: .subtotal) ?? 0
        discountAmount = try c.decodeIfPresent(Double.self, forKey: .discountAmount) ?? 0
        finalAmount = try c.decodeIfPresent(Double.self, forKey: .finalAmount) ?? 0
        paidAmount = try c.decodeIfPresent(Double.self, forKey: .paidAmount) ?? 0
        unpaidAmount = try c.decodeIfPresent(Double.self, forKey: .unpaidAmount) ?? 0
        paymentMethod = try c.decodeIfPresent(String.self, forKey: .paymentMethod) ?? ""
        remark = try c.decodeIfPresent(String.self, forKey: .remark) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "confirmed"
        stockDeducted = try c.decodeIfPresent(Bool.self, forKey: .stockDeducted) ?? false
        items = try c.decodeIfPresent([OrderItem].self, forKey: .items) ?? []
    }
}

struct QueueItem {
    var queueId: Int64
    var kind: String
    var payload: String
    var refId: String
}

struct StoreStats {
    var products: Int = 0
    var customers: Int = 0
    var pending: Int = 0
    var lowStock: Int = 0
    var todayOrders: Int = 0
    var todayAmount: Double = 0
}

struct ReceiptSettings {
    var storeName: String = "档口进销存"
    // 抬头、地址、手机、收款账号、户名等敏感信息不再硬编码在源码里，
    // 由使用者在「设置 → 小票抬头」按需填写，避免仓库泄露经营信息。
    var storeAddress: String = ""
    var storePhone: String = ""
    var storeBank: String = ""
    var storeHolder: String = ""
    var receiptFooter: String = "本档货品不得换款，如有质量问题，请在七天内更换。过期概不负责!\n注:换货请凭此单，不带单不换。(颜色、款型不调换)"
}

enum Formatters {
    static func money(_ v: Double) -> String {
        if abs(v - v.rounded()) < 0.001 { return String(Int(v.rounded())) }
        return String(format: "%.2f", v)
    }

    static var dateTime: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        return f.string(from: Date())
    }

    static var dayCompact: String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f.string(from: Date())
    }
}
