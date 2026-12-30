import Foundation
import SQLite3

/// 本地 SQLite 数据层：与 Android 原生版共用同一套离线优先策略
final class SQLiteDB {
    static let shared = SQLiteDB()
    private var handle: OpaquePointer?

    private init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let path = dir.appendingPathComponent("berrychic_pos.db").path
        if sqlite3_open(path, &handle) != SQLITE_OK {
            print("SQLite open failed: \(path)")
        }
        createSchema()
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func createSchema() {
        let sql = """
        CREATE TABLE IF NOT EXISTS products (
            id TEXT PRIMARY KEY, code TEXT, style_no TEXT, color TEXT, size TEXT, pants_type TEXT,
            barcode TEXT, wholesale_price REAL, cost_price REAL, retail_price REAL,
            stock INTEGER, min_stock INTEGER, image TEXT, hidden INTEGER, updated_at TEXT);
        CREATE INDEX IF NOT EXISTS idx_products_style ON products(style_no);
        CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(barcode);
        CREATE TABLE IF NOT EXISTS customers (
            id TEXT PRIMARY KEY, name TEXT, phone TEXT, tier TEXT,
            credit_limit REAL, balance REAL, total_amount REAL);
        CREATE TABLE IF NOT EXISTS orders (
            id TEXT PRIMARY KEY, order_no TEXT, customer_id TEXT, customer_name TEXT, order_date TEXT,
            total_qty INTEGER, subtotal REAL, discount_amount REAL, final_amount REAL,
            paid_amount REAL, unpaid_amount REAL, payment_method TEXT, remark TEXT, status TEXT,
            operation_id TEXT, created_at TEXT, payload_json TEXT, synced INTEGER DEFAULT 0);
        CREATE INDEX IF NOT EXISTS idx_orders_synced ON orders(synced);
        CREATE TABLE IF NOT EXISTS order_items (
            id TEXT PRIMARY KEY, order_id TEXT, product_id TEXT, code TEXT, style_no TEXT,
            color TEXT, size TEXT, qty INTEGER, price REAL, payload_json TEXT);
        CREATE INDEX IF NOT EXISTS idx_order_items_order ON order_items(order_id);
        CREATE TABLE IF NOT EXISTS sync_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, payload TEXT, ref_id TEXT,
            created_at TEXT, attempts INTEGER DEFAULT 0);
        CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT);
        """
        _ = exec(sql)
    }

    @discardableResult
    func exec(_ sql: String) -> Bool {
        var err: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(handle, sql, nil, nil, &err) == SQLITE_OK
        if !ok, let err = err {
            print("SQLite exec error: \(String(cString: err))")
            sqlite3_free(err)
        }
        return ok
    }

    func begin() { _ = exec("BEGIN") }
    func commit() { _ = exec("COMMIT") }
    func rollback() { _ = exec("ROLLBACK") }

    func query(_ sql: String, bindings: [Any] = [], each: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        for (idx, value) in bindings.enumerated() {
            let pos = Int32(idx + 1)
            switch value {
            case let str as String:
                sqlite3_bind_text(s, pos, str, -1, Self.transient)
            case let num as Int:
                sqlite3_bind_int64(s, pos, Int64(num))
            case let num as Int64:
                sqlite3_bind_int64(s, pos, num)
            case let num as Double:
                sqlite3_bind_double(s, pos, num)
            default:
                sqlite3_bind_null(s, pos)
            }
        }
        while sqlite3_step(s) == SQLITE_ROW {
            each(s)
        }
    }

    private static func str(_ s: OpaquePointer?, _ col: Int32) -> String {
        guard let p = sqlite3_column_text(s, col) else { return "" }
        return String(cString: p)
    }
    private static func num(_ s: OpaquePointer?, _ col: Int32) -> Double { sqlite3_column_double(s, col) }
    private static func int(_ s: OpaquePointer?, _ col: Int32) -> Int { Int(sqlite3_column_int64(s, col)) }

    // MARK: - 商品与库存

    func replaceProducts(_ products: [Product]) {
        begin()
        defer { commit() }
        _ = exec("DELETE FROM products")
        upsertProducts(products)
    }

    func upsertProducts(_ products: [Product]) {
        let sql = """
        INSERT OR REPLACE INTO products
        (id, code, style_no, color, size, pants_type, barcode, wholesale_price, cost_price,
         retail_price, stock, min_stock, image, hidden, updated_at)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        for p in products where !p.id.isEmpty {
            sqlite3_bind_text(s, 1, p.id, -1, Self.transient)
            sqlite3_bind_text(s, 2, p.code, -1, Self.transient)
            sqlite3_bind_text(s, 3, p.styleNo, -1, Self.transient)
            sqlite3_bind_text(s, 4, p.color, -1, Self.transient)
            sqlite3_bind_text(s, 5, p.size, -1, Self.transient)
            sqlite3_bind_text(s, 6, p.pantsType, -1, Self.transient)
            sqlite3_bind_text(s, 7, p.barcode, -1, Self.transient)
            sqlite3_bind_double(s, 8, p.wholesalePrice)
            sqlite3_bind_double(s, 9, p.costPrice)
            sqlite3_bind_double(s, 10, p.retailPrice)
            sqlite3_bind_int64(s, 11, Int64(p.stock))
            sqlite3_bind_int64(s, 12, Int64(p.minStock))
            sqlite3_bind_text(s, 13, p.image, -1, Self.transient)
            sqlite3_bind_int64(s, 14, p.hidden ? 1 : 0)
            sqlite3_bind_text(s, 15, p.updatedAt, -1, Self.transient)
            sqlite3_step(s)
            sqlite3_reset(s)
            sqlite3_clear_bindings(s)
        }
    }

    func queryProducts(keyword: String = "", lowStockOnly: Bool = false, limit: Int = 200) -> [Product] {
        var sql = "SELECT * FROM products WHERE hidden=0"
        var args: [Any] = []
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kw.isEmpty {
            sql += " AND (style_no LIKE ? OR code LIKE ? OR color LIKE ? OR size LIKE ? OR barcode LIKE ? OR pants_type LIKE ?)"
            for _ in 0..<6 { args.append("%\(kw)%") }
        }
        if lowStockOnly { sql += " AND stock <= min_stock" }
        sql += " ORDER BY style_no DESC, color, size LIMIT ?"
        args.append(limit)
        var out: [Product] = []
        query(sql, bindings: args) { s in
            var p = Product()
            p.id = Self.str(s, 0); p.code = Self.str(s, 1); p.styleNo = Self.str(s, 2)
            p.color = Self.str(s, 3); p.size = Self.str(s, 4); p.pantsType = Self.str(s, 5)
            p.barcode = Self.str(s, 6); p.wholesalePrice = Self.num(s, 7); p.costPrice = Self.num(s, 8)
            p.retailPrice = Self.num(s, 9); p.stock = Self.int(s, 10); p.minStock = Self.int(s, 11)
            p.image = Self.str(s, 12); p.hidden = Self.int(s, 13) != 0; p.updatedAt = Self.str(s, 14)
            out.append(p)
        }
        return out
    }

    func findProduct(code: String) -> Product? {
        let q = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        var found: Product?
        query("SELECT * FROM products WHERE barcode=? OR code=? OR style_no=? ORDER BY stock DESC LIMIT 1",
              bindings: [q, q, q]) { s in
            var p = Product()
            p.id = Self.str(s, 0); p.code = Self.str(s, 1); p.styleNo = Self.str(s, 2)
            p.color = Self.str(s, 3); p.size = Self.str(s, 4); p.pantsType = Self.str(s, 5)
            p.barcode = Self.str(s, 6); p.wholesalePrice = Self.num(s, 7); p.costPrice = Self.num(s, 8)
            p.retailPrice = Self.num(s, 9); p.stock = Self.int(s, 10); p.minStock = Self.int(s, 11)
            p.image = Self.str(s, 12); p.updatedAt = Self.str(s, 14)
            found = p
        }
        return found
    }

    // MARK: - 客户

    func replaceCustomers(_ customers: [Customer]) {
        begin()
        defer { commit() }
        _ = exec("DELETE FROM customers")
        let sql = "INSERT OR REPLACE INTO customers (id,name,phone,tier,credit_limit,balance,total_amount) VALUES (?,?,?,?,?,?,?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        for c in customers where !c.id.isEmpty {
            sqlite3_bind_text(s, 1, c.id, -1, Self.transient)
            sqlite3_bind_text(s, 2, c.name, -1, Self.transient)
            sqlite3_bind_text(s, 3, c.phone, -1, Self.transient)
            sqlite3_bind_text(s, 4, c.tier, -1, Self.transient)
            sqlite3_bind_double(s, 5, c.creditLimit)
            sqlite3_bind_double(s, 6, c.balance)
            sqlite3_bind_double(s, 7, c.totalAmount)
            sqlite3_step(s)
            sqlite3_reset(s)
            sqlite3_clear_bindings(s)
        }
    }

    func getCustomers() -> [Customer] {
        var out: [Customer] = []
        query("SELECT * FROM customers ORDER BY name") { s in
            var c = Customer()
            c.id = Self.str(s, 0); c.name = Self.str(s, 1); c.phone = Self.str(s, 2)
            c.tier = Self.str(s, 3); c.creditLimit = Self.num(s, 4); c.balance = Self.num(s, 5)
            c.totalAmount = Self.num(s, 6)
            out.append(c)
        }
        return out
    }

    // MARK: - 离线订单与同步队列

    func saveLocalOrder(_ order: SalesOrder) {
        begin()
        defer { commit() }
        let ov = """
        INSERT OR REPLACE INTO orders
        (id,order_no,customer_id,customer_name,order_date,total_qty,subtotal,discount_amount,
         final_amount,paid_amount,unpaid_amount,payment_method,remark,status,operation_id,
         created_at,payload_json,synced) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0)
        """
        var os: OpaquePointer?
        if sqlite3_prepare_v2(handle, ov, -1, &os, nil) == SQLITE_OK, let s = os {
            sqlite3_bind_text(s, 1, order.id, -1, Self.transient)
            sqlite3_bind_text(s, 2, order.orderNo, -1, Self.transient)
            sqlite3_bind_text(s, 3, order.customerId, -1, Self.transient)
            sqlite3_bind_text(s, 4, order.customerName, -1, Self.transient)
            sqlite3_bind_text(s, 5, order.orderDate, -1, Self.transient)
            sqlite3_bind_int64(s, 6, Int64(order.totalQty))
            sqlite3_bind_double(s, 7, order.subtotal)
            sqlite3_bind_double(s, 8, order.discountAmount)
            sqlite3_bind_double(s, 9, order.finalAmount)
            sqlite3_bind_double(s, 10, order.paidAmount)
            sqlite3_bind_double(s, 11, order.unpaidAmount)
            sqlite3_bind_text(s, 12, order.paymentMethod, -1, Self.transient)
            sqlite3_bind_text(s, 13, order.remark, -1, Self.transient)
            sqlite3_bind_text(s, 14, order.status, -1, Self.transient)
            sqlite3_bind_text(s, 15, order.operationId, -1, Self.transient)
            sqlite3_bind_text(s, 16, order.createdAt, -1, Self.transient)
            let payload = (try? JSONEncoder().encode(order)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            sqlite3_bind_text(s, 17, payload, -1, Self.transient)
            sqlite3_step(s)
            sqlite3_finalize(s)
        }

        let iv = "INSERT OR REPLACE INTO order_items (id,order_id,product_id,code,style_no,color,size,qty,price,payload_json) VALUES (?,?,?,?,?,?,?,?,?,?)"
        var isStmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, iv, -1, &isStmt, nil) == SQLITE_OK, let s = isStmt {
            for it in order.items {
                sqlite3_bind_text(s, 1, it.id, -1, Self.transient)
                sqlite3_bind_text(s, 2, order.id, -1, Self.transient)
                sqlite3_bind_text(s, 3, it.productId, -1, Self.transient)
                sqlite3_bind_text(s, 4, it.code, -1, Self.transient)
                sqlite3_bind_text(s, 5, it.styleNo, -1, Self.transient)
                sqlite3_bind_text(s, 6, it.color, -1, Self.transient)
                sqlite3_bind_text(s, 7, it.size, -1, Self.transient)
                sqlite3_bind_int64(s, 8, Int64(it.qty))
                sqlite3_bind_double(s, 9, it.price)
                let raw = (try? JSONEncoder().encode(it)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                sqlite3_bind_text(s, 10, raw, -1, Self.transient)
                sqlite3_step(s)
                sqlite3_reset(s)
                sqlite3_clear_bindings(s)
            }
            sqlite3_finalize(s)
        }

        // 扣减本地库存
        for it in order.items {
            _ = exec("UPDATE products SET stock = MAX(0, stock - \(it.qty)) WHERE id = '\(it.productId.replacingOccurrences(of: "'", with: "''"))'")
        }
        enqueue(kind: "order", payload: encoded(order), refId: order.id)
    }

    private func encoded<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func enqueue(kind: String, payload: String, refId: String) {
        let sql = "INSERT INTO sync_queue (kind,payload,ref_id,created_at,attempts) VALUES (?,?,?,?,0)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        sqlite3_bind_text(s, 1, kind, -1, Self.transient)
        sqlite3_bind_text(s, 2, payload, -1, Self.transient)
        sqlite3_bind_text(s, 3, refId, -1, Self.transient)
        sqlite3_bind_text(s, 4, String(Date().timeIntervalSince1970), -1, Self.transient)
        sqlite3_step(s)
    }

    func getQueue(kind: String) -> [QueueItem] {
        var out: [QueueItem] = []
        query("SELECT id,kind,payload,ref_id FROM sync_queue WHERE kind=? ORDER BY id LIMIT 50",
              bindings: [kind]) { s in
            out.append(QueueItem(queueId: Int64(sqlite3_column_int64(s, 0)),
                                 kind: Self.str(s, 1), payload: Self.str(s, 2), refId: Self.str(s, 3)))
        }
        return out
    }

    func removeQueue(_ queueId: Int64) {
        _ = exec("DELETE FROM sync_queue WHERE id = \(queueId)")
    }

    func bumpQueue(_ queueId: Int64) {
        _ = exec("UPDATE sync_queue SET attempts = attempts + 1 WHERE id = \(queueId)")
    }

    /// 全量拉取后重放未上传订单的本地库存预占，避免把离线扣减冲掉
    func applyPendingOrderReservations() {
        var deductions: [(String, Int)] = []
        query("SELECT oi.product_id, oi.qty FROM order_items oi JOIN orders o ON o.id=oi.order_id WHERE o.synced=0") { s in
            deductions.append((Self.str(s, 0), Self.int(s, 1)))
        }
        for (pid, qty) in deductions where !pid.isEmpty && qty > 0 {
            _ = exec("UPDATE products SET stock = MAX(0, stock - \(qty)) WHERE id = '\(pid.replacingOccurrences(of: "'", with: "''"))'")
        }
    }

    func markOrderSynced(_ orderId: String) {
        _ = exec("UPDATE orders SET synced=1 WHERE id = '\(orderId.replacingOccurrences(of: "'", with: "''"))'")
    }

    func getOrderWithItems(_ orderId: String) -> SalesOrder? {
        var payload = ""
        query("SELECT payload_json FROM orders WHERE id=?", bindings: [orderId]) { s in
            payload = Self.str(s, 0)
        }
        guard !payload.isEmpty, let json = payload.data(using: .utf8),
              var order = try? JSONDecoder().decode(SalesOrder.self, from: json) else { return nil }
        var items: [OrderItem] = []
        query("SELECT payload_json FROM order_items WHERE order_id=?", bindings: [orderId]) { s in
            let raw = Self.str(s, 0)
            if let d = raw.data(using: .utf8), let it = try? JSONDecoder().decode(OrderItem.self, from: d) {
                items.append(it)
            }
        }
        order.items = items
        return order
    }

    // MARK: - 统计与设置

    var stats: StoreStats {
        var st = StoreStats()
        query("SELECT COUNT(*) FROM products WHERE hidden=0") { s in st.products = Self.int(s, 0) }
        query("SELECT COUNT(*) FROM customers") { s in st.customers = Self.int(s, 0) }
        query("SELECT COUNT(*) FROM sync_queue") { s in st.pending = Self.int(s, 0) }
        query("SELECT COUNT(*) FROM products WHERE hidden=0 AND stock<=min_stock") { s in st.lowStock = Self.int(s, 0) }
        query("SELECT COUNT(*), COALESCE(SUM(final_amount),0) FROM orders WHERE substr(order_date,1,10)=date('now','localtime')") { s in
            st.todayOrders = Self.int(s, 0)
            st.todayAmount = Self.num(s, 1)
        }
        return st
    }

    func setting(_ key: String, default def: String = "") -> String {
        var value = def
        query("SELECT value FROM settings WHERE key=?", bindings: [key]) { s in value = Self.str(s, 0) }
        return value
    }

    func setSetting(_ key: String, _ value: String) {
        let sql = "INSERT OR REPLACE INTO settings (key,value) VALUES (?,?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        sqlite3_bind_text(s, 1, key, -1, Self.transient)
        sqlite3_bind_text(s, 2, value, -1, Self.transient)
        sqlite3_step(s)
    }

    var receiptSettings: ReceiptSettings {
        var r = ReceiptSettings()
        r.storeName = setting("storeName", default: r.storeName)
        r.storeAddress = setting("storeAddress", default: r.storeAddress)
        r.storePhone = setting("storePhone", default: r.storePhone)
        r.storeBank = setting("storeBank", default: r.storeBank)
        r.storeHolder = setting("storeHolder", default: r.storeHolder)
        r.receiptFooter = setting("receiptFooter", default: r.receiptFooter)
        return r
    }

    func clearBusinessData() {
        _ = exec("DELETE FROM products; DELETE FROM customers; DELETE FROM orders; DELETE FROM order_items; DELETE FROM sync_queue;")
    }
}
