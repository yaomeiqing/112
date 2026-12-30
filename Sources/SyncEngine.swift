import Foundation
import SwiftUI
import Combine

/// 同步引擎：先上传离线队列（幂等 operationId），无积压后再拉全量库存与客户
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()
    @Published var busy = false
    @Published var message = ""
    private var isRunning = false

    private init() {}

    func flush() async -> String { await run(pull: false) }
    func sync() async -> String { await run(pull: true) }

    private func run(pull: Bool) async -> String {
        if isRunning { return "同步进行中，请稍候" }
        let api = APIClient.shared
        let db = SQLiteDB.shared
        guard api.isLoggedIn else { return "尚未登录，请先登录账号" }
        guard api.isOnline else { return "当前离线，数据已保存在本机，联网后会自动上传" }

        isRunning = true
        busy = true
        defer { isRunning = false; busy = false }
        var uploaded = 0

        for q in db.getQueue(kind: "order") {
            guard let order = db.getOrderWithItems(q.refId) else {
                db.removeQueue(q.queueId)
                continue
            }
            do {
                try await api.createOrder(order)
                db.markOrderSynced(order.id)
                db.removeQueue(q.queueId)
                uploaded += 1
            } catch {
                db.bumpQueue(q.queueId)
                let msg = "离线单 \(order.orderNo) 上传失败：\(error.localizedDescription)"
                self.message = msg
                return msg
            }
        }

        for q in db.getQueue(kind: "product_batch") {
            guard let data = q.payload.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                db.removeQueue(q.queueId)
                continue
            }
            do {
                let saved = try await api.createProductsBatch(payload: dict)
                db.upsertProducts(saved)
                db.removeQueue(q.queueId)
                uploaded += 1
            } catch {
                db.bumpQueue(q.queueId)
                let msg = "离线拍款上新上传失败：\(error.localizedDescription)"
                self.message = msg
                return msg
            }
        }

        if pull && db.getQueue(kind: "order").isEmpty && db.getQueue(kind: "product_batch").isEmpty {
            do {
                let products = try await api.fetchProducts()
                let customers = try await api.fetchCustomers()
                db.replaceProducts(products)
                db.applyPendingOrderReservations()
                db.replaceCustomers(customers)
                let f = DateFormatter()
                f.dateFormat = "MM-dd HH:mm"
                api.lastSync = f.string(from: Date())
                let msg = "同步完成：商品 \(products.count) 个，客户 \(customers.count) 位"
                    + (uploaded > 0 ? "，上传离线单 \(uploaded) 笔" : "")
                self.message = msg
                return msg
            } catch {
                let msg = "拉取库存失败：\(error.localizedDescription)"
                self.message = msg
                return msg
            }
        }

        let msg = uploaded > 0 ? "已上传 \(uploaded) 笔离线数据" : "已是最新"
        self.message = msg
        return msg
    }
}
