import Foundation

/// 一张编码标签的参数（对应小程序「编码打印」队列项）
struct LabelItem: Identifiable {
    var id = UUID()
    var styleNo: String = ""
    var color: String = ""
    var pantsType: String = ""
    var size: String = ""
    var qty: Int = 1
    var doubleSize: Bool = false

    var totalLabels: Int { max(1, min(999, qty)) }
}

/// 标签纸参数，与小程序 labelSettings 使用同一批 setting key
struct LabelSettings {
    var protocolName: String = "tspl"
    var labelWidth: Int = 40
    var labelHeight: Int = 30
    var gap: Int = 3

    static func load() -> LabelSettings {
        let db = SQLiteDB.shared
        var s = LabelSettings()
        s.protocolName = db.setting("label_protocol", default: "tspl") == "escpos" ? "escpos" : "tspl"
        s.labelWidth = Int(db.setting("label_width", default: "40")) ?? 40
        s.labelHeight = Int(db.setting("label_height", default: "30")) ?? 30
        s.gap = Int(db.setting("label_gap", default: "3")) ?? 3
        return s
    }

    func save() {
        let db = SQLiteDB.shared
        db.setSetting("label_protocol", protocolName)
        db.setSetting("label_width", String(max(20, min(48, labelWidth))))
        db.setSetting("label_height", String(max(20, min(120, labelHeight))))
        db.setSetting("label_gap", String(max(0, min(10, gap))))
    }
}

/// 汉印 D25BT 等 TSPL 标签打印机指令生成（GBK，203dpi，1mm = 8 dots）
/// 逻辑与 miniprogram/utils/printer.js 的 TSPL 实现一致
enum LabelBuilder {
    private static let font = "TSS24.BF2"
    private static let dotsPerMM = 8

    private static var gbk: String.Encoding {
        let cf = CFStringEncoding(0x80000628) // kCFStringEncodingGBK_95
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    static func data(_ text: String) -> Data {
        text.data(using: gbk) ?? text.data(using: .utf8)!
    }

    private static func line(_ text: String) -> Data {
        data(text + "\r\n")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "[\"]")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func textWidth(_ text: String, mul: Int) -> Int {
        var dots = 0
        for ch in text {
            let scalar = ch.unicodeScalars.first?.value ?? 0
            dots += (scalar > 0x7F ? 24 : 12) * mul
        }
        return dots
    }

    private static func trim(_ text: String, maxDots: Int, mul: Int) -> String {
        var out = ""
        var dots = 0
        for ch in text {
            let scalar = ch.unicodeScalars.first?.value ?? 0
            let w = (scalar > 0x7F ? 24 : 12) * mul
            if dots + w > maxDots { break }
            out.append(ch)
            dots += w
        }
        return out
    }

    private static func header(_ cfg: LabelSettings) -> [Data] {
        let w = max(20, min(48, cfg.labelWidth))
        let h = max(20, min(120, cfg.labelHeight))
        let g = max(0, min(10, cfg.gap))
        return [
            line("SIZE \(w) mm,\(h) mm"),
            line("GAP \(g) mm,0 mm"),
            line("DIRECTION 0,0"),
            line("CLS")
        ]
    }

    private static func textCmd(x: Int, y: Int, text: String, mul: Int, bold: Bool) -> [Data] {
        let safe = escape(text)
        let cmd = "TEXT \(x),\(y),\"\(font)\",0,\(mul),\(mul),\"\(safe)\"\r\n"
        if bold {
            return [line(cmd), line("TEXT \(x + 1),\(y),\"\(font)\",0,\(mul),\(mul),\"\(safe)\"\r\n")]
        }
        return [line(cmd)]
    }

    static func codeLabels(_ items: [LabelItem], cfg: LabelSettings) -> Data {
        cfg.protocolName == "escpos" ? codeLabelsESC(items) : codeLabelsTSPL(items, cfg: cfg)
    }

    static func codeLabelsTSPL(_ items: [LabelItem], cfg: LabelSettings) -> Data {
        let widthDots = min(48, max(20, cfg.labelWidth)) * dotsPerMM
        let heightDots = max(20, cfg.labelHeight) * dotsPerMM
        let pad = 8
        let maxTextDots = max(24, widthDots - pad * 2)
        var parts: [Data] = []

        for item in items {
            let copies = item.totalLabels
            let fields: [(String, Int)] = [
                ("款号：" + item.styleNo, 2),
                ("颜色：" + item.color, item.doubleSize ? 2 : 1),
                ("裤型：" + item.pantsType, item.doubleSize ? 2 : 1),
                ("尺码：" + item.size, item.doubleSize ? 2 : 1)
            ]
            var rows: [(text: String, mul: Int)] = []
            for field in fields {
                if let sep = field.0.firstIndex(of: "：") {
                    let val = field.0[field.0.index(after: sep)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty { rows.append((text: field.0, mul: field.1)) }
                }
            }
            if rows.isEmpty { rows.append(("款号：-", 2)) }

            parts.append(contentsOf: header(cfg))
            let rowHeight = (heightDots - pad * 2) / max(1, rows.count)
            var y = pad
            for r in rows {
                var mul = r.mul
                if textWidth(r.text, mul: mul) > maxTextDots { mul = 1 }
                let text = trim(r.text, maxDots: maxTextDots, mul: mul)
                parts.append(contentsOf: textCmd(x: pad, y: y, text: text, mul: mul, bold: false))
                y += min(rowHeight, mul * 24 + 10)
            }
            parts.append(line("PRINT 1,\(copies)"))
        }
        var out = Data()
        for p in parts { out.append(p) }
        return out
    }

    /// 连续纸模式：对应网站/小程序「编码打印」40mm × 30mm 无边框 ESC/POS 标签
    static func codeLabelsESC(_ items: [LabelItem]) -> Data {
        let initCmd: [UInt8] = [0x1B, 0x40]
        let left: [UInt8] = [0x1B, 0x61, 0x00]
        let boldOn: [UInt8] = [0x1B, 0x45, 0x01]
        let boldOff: [UInt8] = [0x1B, 0x45, 0x00]
        let doubleOn: [UInt8] = [0x1D, 0x21, 0x11]
        let doubleOff: [UInt8] = [0x1D, 0x21, 0x00]
        let cut: [UInt8] = [0x1D, 0x56, 0x42, 0x00]
        var out = Data()
        for item in items {
            for _ in 0..<item.totalLabels {
                out.append(contentsOf: initCmd)
                out.append(contentsOf: left)
                out.append(contentsOf: boldOn)
                out.append(data("款号：" + item.styleNo + "\n"))
                out.append(contentsOf: boldOff)
                if item.doubleSize { out.append(contentsOf: doubleOn) }
                if !item.color.isEmpty { out.append(data("颜色：" + item.color + "\n")) }
                if !item.pantsType.isEmpty { out.append(data("裤型：" + item.pantsType + "\n")) }
                if !item.size.isEmpty { out.append(data("尺码：" + item.size + "\n")) }
                out.append(contentsOf: doubleOff)
                out.append(contentsOf: [UInt8](repeating: 0x0A, count: 6))
                out.append(contentsOf: cut)
            }
        }
        return out
    }

    static func selfTest(_ cfg: LabelSettings) -> Data {
        if cfg.protocolName == "escpos" {
            var out = Data([0x1B, 0x40])
            out.append(data("BLE LABEL TEST / 标签测试\n"))
            out.append(contentsOf: [0x0A, 0x0A, 0x0A])
            return out
        }
        var parts = header(cfg)
        parts.append(line("TEXT 8,8,\"\(font)\",0,2,2,\"BLE OK 标签测试\""))
        parts.append(line("PRINT 1,1"))
        var out = Data()
        for p in parts { out.append(p) }
        return out
    }
}
